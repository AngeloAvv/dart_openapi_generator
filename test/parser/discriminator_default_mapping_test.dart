import 'dart:io';

import 'package:dart_openapi_generator/src/model/openapi_parse_exception.dart';
import 'package:dart_openapi_generator/src/model/schema_object.dart';
import 'package:dart_openapi_generator/src/parser/openapi_parser.dart';
import 'package:dart_openapi_generator/src/parser/source_map.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import '../support/fixtures.dart';

Object? _plain(Object? node) => switch (node) {
  YamlMap() => {
    for (final e in node.entries) e.key.toString(): _plain(e.value),
  },
  YamlList() => [for (final e in node) _plain(e)],
  _ => node,
};

Map<String, SchemaObject> _parse(Object? raw) =>
    const OpenApiParser()
        .parse(
          Map<String, dynamic>.from(_plain(raw)! as Map),
          const SourceMap.empty(),
        )
        .schemas;

void main() {
  late Map<String, SchemaObject> schemas;

  setUpAll(() async {
    schemas = _parse(
      loadYaml(
        File(
          await fixturePath('discriminator_default_mapping.yaml'),
        ).readAsStringSync(),
      ),
    );
  });

  group('discriminator defaultMapping', () {
    test('a oneOf keeps the schema name of its default', () {
      final shape = schemas['Shape'] as OneOfSchema;
      expect(shape.discriminatorDefaultMapping, 'GenericShape');
    });

    test('an allOf base keeps it, and the default is one of the variants', () {
      final animal = schemas['Animal'] as OneOfSchema;
      expect(animal.discriminatorDefaultMapping, 'OtherAnimal');
      expect(animal.variants.map((v) => v.name), contains('OtherAnimal'));
    });

    test('a discriminator without one has none', () {
      final spec = {
        'openapi': '3.2.0',
        'info': {'title': 't', 'version': '1'},
        'paths': <String, Object?>{},
        'components': {
          'schemas': {
            'A': {
              'type': 'object',
              'properties': {
                'k': {'type': 'string'},
              },
            },
            'B': {
              'type': 'object',
              'properties': {
                'k': {'type': 'string'},
              },
            },
            'U': {
              'oneOf': [
                {r'$ref': '#/components/schemas/A'},
                {r'$ref': '#/components/schemas/B'},
              ],
              'discriminator': {'propertyName': 'k'},
            },
          },
        },
      };
      expect(
        (_parse(spec)['U'] as OneOfSchema).discriminatorDefaultMapping,
        isNull,
      );
    });

    test('a default that is not a variant of the oneOf is rejected', () {
      final spec = {
        'openapi': '3.2.0',
        'info': {'title': 't', 'version': '1'},
        'paths': <String, Object?>{},
        'components': {
          'schemas': {
            'A': {
              'type': 'object',
              'properties': {
                'k': {'type': 'string'},
              },
            },
            'B': {
              'type': 'object',
              'properties': {
                'k': {'type': 'string'},
              },
            },
            'C': {
              'type': 'object',
              'properties': {
                'k': {'type': 'string'},
              },
            },
            'U': {
              'oneOf': [
                {r'$ref': '#/components/schemas/A'},
                {r'$ref': '#/components/schemas/B'},
              ],
              'discriminator': {
                'propertyName': 'k',
                'defaultMapping': '#/components/schemas/C',
              },
            },
          },
        },
      };
      expect(() => _parse(spec), throwsA(anything));
    });

    Map<String, Object?> animalSpec(String defaultMapping) => {
      'openapi': '3.2.0',
      'info': {'title': 't', 'version': '1'},
      'paths': <String, Object?>{},
      'components': {
        'schemas': {
          'Animal': {
            'type': 'object',
            'properties': {
              'kind': {'type': 'string'},
            },
            'discriminator': {
              'propertyName': 'kind',
              'defaultMapping': defaultMapping,
            },
          },
          'Dog': {
            'allOf': [
              {r'$ref': '#/components/schemas/Animal'},
              {
                'type': 'object',
                'properties': {
                  'barks': {'type': 'boolean'},
                },
              },
            ],
          },
          'Stray': {
            'type': 'object',
            'properties': {
              'kind': {'type': 'string'},
            },
          },
        },
      },
    };

    test('an allOf default that is unresolved, unrelated or the base itself '
        'is rejected', () {
      for (final bad in [
        '#/components/schemas/NoSuch',
        '#/components/schemas/Stray',
        '#/components/schemas/Animal',
      ]) {
        expect(
          () => _parse(animalSpec(bad)),
          throwsA(
            isA<OpenApiParseException>().having(
              (e) => e.jsonPointer,
              'jsonPointer',
              '#/components/schemas/Animal/discriminator/defaultMapping',
            ),
          ),
          reason: bad,
        );
      }
    });

    test('a percent-encoded allOf default names its subtype', () {
      final animal =
          _parse(animalSpec('#/components/schemas/Do%67'))['Animal']
              as OneOfSchema;
      expect(animal.discriminatorDefaultMapping, 'Dog');
    });

    test('an allOf default naming an alias of a mapped subtype shares its '
        'variant', () {
      final spec = animalSpec('#/components/schemas/DogAlias');
      final schemas = (spec['components'] as Map)['schemas'] as Map;
      schemas['DogAlias'] = {r'$ref': '#/components/schemas/Dog'};
      (schemas['Animal'] as Map)['discriminator'] = {
        'propertyName': 'kind',
        'mapping': {'dog': '#/components/schemas/Dog'},
        'defaultMapping': '#/components/schemas/DogAlias',
      };
      final animal = _parse(spec)['Animal'] as OneOfSchema;
      expect(animal.discriminatorDefaultMapping, 'Dog');
      expect(animal.variants, hasLength(1));
    });

    test('an alias with sibling fields still shares the subtype variant', () {
      final spec = animalSpec('#/components/schemas/DogAlias');
      final schemas = (spec['components'] as Map)['schemas'] as Map;
      schemas['DogAlias'] = {
        r'$ref': '#/components/schemas/Dog',
        'description': 'Alias for Dog',
      };
      (schemas['Animal'] as Map)['discriminator'] = {
        'propertyName': 'kind',
        'mapping': {'dog': '#/components/schemas/Dog'},
        'defaultMapping': '#/components/schemas/DogAlias',
      };
      final animal = _parse(spec)['Animal'] as OneOfSchema;
      expect(animal.discriminatorDefaultMapping, 'Dog');
      expect(animal.variants, hasLength(1));
    });

    test('a oneOf default naming an alias of a variant is accepted', () {
      final spec = {
        'openapi': '3.2.0',
        'info': {'title': 't', 'version': '1'},
        'paths': <String, Object?>{},
        'components': {
          'schemas': {
            'GenericShape': {
              'type': 'object',
              'properties': {
                'k': {'type': 'string'},
              },
            },
            'Alias': {r'$ref': '#/components/schemas/GenericShape'},
            'U': {
              'oneOf': [
                {r'$ref': '#/components/schemas/Alias'},
              ],
              'discriminator': {
                'propertyName': 'k',
                'defaultMapping': '#/components/schemas/Alias',
              },
            },
          },
        },
      };
      expect(
        (_parse(spec)['U'] as OneOfSchema).discriminatorDefaultMapping,
        'GenericShape',
      );
    });
  });
}

import 'dart:io';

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
  });
}

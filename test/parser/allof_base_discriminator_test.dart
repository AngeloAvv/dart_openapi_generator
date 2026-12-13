import 'dart:io';

import 'package:dart_openapi_generator/src/model/schema_object.dart';
import 'package:dart_openapi_generator/src/model/spec_document.dart';
import 'package:dart_openapi_generator/src/parser/discriminated_base.dart';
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

void main() {
  late Map<String, SchemaObject> schemas;
  late SpecDocument spec;

  setUpAll(() async {
    final raw = loadYaml(
      File(
        await fixturePath('allof_base_discriminator.yaml'),
      ).readAsStringSync(),
    );
    spec = const OpenApiParser().parse(
      Map<String, dynamic>.from(_plain(raw)! as Map),
      const SourceMap.empty(),
    );
    schemas = spec.schemas;
  });

  group('discriminator on an allOf base', () {
    test('the base becomes a oneOf over the mapped subtypes', () {
      final animal = schemas['Animal'];
      expect(animal, isA<OneOfSchema>());
      animal as OneOfSchema;
      expect(animal.discriminatorPropertyName, 'kind');
      expect(animal.discriminatorMapping, {
        'cat': '#/components/schemas/Cat',
        'dog': '#/components/schemas/Dog',
        'bird': '#/components/schemas/Bird',
      });
      expect(animal.variants.map((v) => v.name), ['Cat', 'Dog', 'Bird']);
    });

    test('without a mapping the variants are the schemas extending it', () {
      final vehicle = schemas['Vehicle'] as OneOfSchema;
      expect(vehicle.discriminatorMapping, isNull);
      expect(vehicle.variants.map((v) => v.name), ['Bike', 'Car']);
    });

    test('the subtypes stay allOf compositions', () {
      expect(schemas['Cat'], isA<AllOfSchema>());
    });

    test('a subtype that wraps only the base keeps its own identity', () {
      final animal = schemas['Animal']! as OneOfSchema;
      expect(schemas['Bird']!.name, 'Bird');
      expect(animal.variants.map((v) => v.name), contains('Bird'));
    });

    test('a mapping of the base to itself is not a variant', () {
      final animal = schemas['Animal']! as OneOfSchema;
      expect(animal.discriminatorMapping!.keys, isNot(contains('base')));
    });

    test('a densely shared allOf graph is walked once per schema', () {
      // Each level extends the previous one twice: 2^40 paths, 41 schemas,
      // none of which extends Base.
      const base = ObjectSchema(name: 'Base', properties: [], required: []);
      final graph = <String, SchemaObject>{
        'Base': base,
        'L0': const AllOfSchema(
          name: 'L0',
          schemas: [ObjectSchema(name: 'Other', properties: [], required: [])],
        ),
      };
      for (var i = 1; i < 40; i++) {
        final previous = graph['L${i - 1}']!;
        graph['L$i'] = AllOfSchema(name: 'L$i', schemas: [previous, previous]);
      }
      final promoted = promoteDiscriminatedBases(graph, {
        'Base': {
          'discriminator': {'propertyName': 'kind'},
        },
      });
      expect(promoted['Base'], isA<ObjectSchema>());
    }, timeout: const Timeout(Duration(seconds: 10)));

    test('an operation that references the base gets the union', () {
      final get = spec.operations.firstWhere(
        (o) => o.operationId == 'getAnimal',
      );
      expect(get.responses['200']!.schema, isA<OneOfSchema>());
    });

    test('an inline allOf over the base inherits its object members', () {
      final tag = spec.operations.firstWhere(
        (o) => o.operationId == 'tagAnimal',
      );
      for (final schema in [
        tag.requestBody!.schema!,
        tag.responses['200']!.schema!,
      ]) {
        schema as AllOfSchema;
        final base = schema.schemas.first;
        expect(base, isA<ObjectSchema>());
        expect((base as ObjectSchema).required, ['kind']);
      }
    });

    test('a base nobody extends stays an object', () {
      final objectOnly = const OpenApiParser().parse({
        'openapi': '3.0.3',
        'info': {'title': 'T', 'version': '1'},
        'paths': <String, dynamic>{},
        'components': {
          'schemas': {
            'Lonely': {
              'type': 'object',
              'properties': {
                'kind': {'type': 'string'},
              },
              'discriminator': {'propertyName': 'kind'},
            },
          },
        },
      }, const SourceMap.empty());
      expect(objectOnly.schemas['Lonely'], isA<ObjectSchema>());
    });
  });
}

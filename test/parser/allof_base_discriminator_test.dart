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

void main() {
  late Map<String, SchemaObject> schemas;

  setUpAll(() async {
    final raw = loadYaml(
      File(
        await fixturePath('allof_base_discriminator.yaml'),
      ).readAsStringSync(),
    );
    schemas =
        const OpenApiParser()
            .parse(
              Map<String, dynamic>.from(_plain(raw)! as Map),
              const SourceMap.empty(),
            )
            .schemas;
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
      });
      expect(animal.variants.map((v) => v.name), ['Cat', 'Dog']);
    });

    test('without a mapping the variants are the schemas extending it', () {
      final vehicle = schemas['Vehicle'] as OneOfSchema;
      expect(vehicle.discriminatorMapping, isNull);
      expect(vehicle.variants.map((v) => v.name), ['Bike', 'Car']);
    });

    test('the subtypes stay allOf compositions', () {
      expect(schemas['Cat'], isA<AllOfSchema>());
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

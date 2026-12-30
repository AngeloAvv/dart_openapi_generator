import 'package:dart_openapi_generator/src/model/schema_object.dart';
import 'package:dart_openapi_generator/src/parser/openapi_parser.dart';
import 'package:dart_openapi_generator/src/parser/source_map.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';

typedef Json = Map<String, dynamic>;

Map<String, SchemaObject> _parse(Json schemas) =>
    const OpenApiParser().parse({
      'openapi': '3.1.0',
      'info': {'title': 't', 'version': '1'},
      'paths': <String, dynamic>{},
      'components': {'schemas': schemas},
    }, const SourceMap.empty()).schemas;

Json _object(Json properties) => {'type': 'object', 'properties': properties};

SchemaObject _property(SchemaObject schema, String name) =>
    (schema as ObjectSchema).properties
        .firstWhere((p) => p.specName == name)
        .schema;

const Json _text = {'type': 'string'};

void main() {
  for (final keyword in ['oneOf', 'anyOf']) {
    test('$keyword: null makes a reference or a union nullable', () {
      final schemas = _parse({
        'Foo': _object({'a': _text}),
        'Holder': _object({
          'ref': {
            keyword: [
              {r'$ref': '#/components/schemas/Foo'},
              {'type': 'null'},
            ],
          },
          'union': {
            keyword: [
              {'type': 'null'},
              _text,
              {'type': 'integer'},
            ],
          },
        }),
      });
      final ref = _property(schemas['Holder']!, 'ref');
      expect((ref.name, ref.isNullable), ('Foo', true));
      final union = _property(schemas['Holder']!, 'union') as OneOfSchema;
      expect((union.name, union.isNullable), ('HolderUnion', true));
      expect(union.variants, hasLength(2));
    });
  }

  test('an object without properties stays a map', () {
    final schemas = _parse({
      'Holder': _object({
        'free': {'type': 'object'},
        'map': {'type': 'object', 'additionalProperties': _text},
        'wrapped': {
          'allOf': [
            {'type': 'object', 'additionalProperties': _text},
          ],
        },
      }),
    });
    expect(schemas.keys, ['Holder']);
    expect(_property(schemas['Holder']!, 'wrapped'), isA<ObjectSchema>());
  });

  test('names never take the one of a component, wherever it is', () {
    final schemas = _parse({
      'Holder': _object({
        'item': _object({'a': _text}),
      }),
      'holder_item': _text,
      'HolderItem2': _text,
    });
    expect(_property(schemas['Holder']!, 'item').name, 'HolderItem3');
  });

  test('a reference to an inline schema shares its class', () {
    for (final holderFirst in [true, false]) {
      final holder = {
        'Holder': _object({
          'item': _object({'a': _text}),
        }),
      };
      final other = {
        'Other': _object({
          'same': {r'$ref': '#/components/schemas/Holder/properties/item'},
        }),
      };
      final schemas = _parse(
        holderFirst ? {...holder, ...other} : {...other, ...holder},
      );
      expect(
        schemas.keys,
        unorderedEquals(['Holder', 'Other', 'HolderItem']),
        reason: 'holderFirst: $holderFirst',
      );
      expect(_property(schemas['Holder']!, 'item').name, 'HolderItem');
      expect(_property(schemas['Other']!, 'same').name, 'HolderItem');
    }
  });

  test('a reference shares the class of a composed or collapsed schema', () {
    final item = _object({
      'a/b': _object({'c': _text}),
    });
    final holders = <String, Json>{
      'properties/a~1b': {
        ...item,
        'allOf': [
          {'type': 'object'},
        ],
      },
      'allOf/1/properties/a~1b': {
        'allOf': [
          _object({'z': _text}),
          item,
        ],
      },
      'oneOf/1/properties/a~1b': {
        'oneOf': [
          {'type': 'null'},
          item,
          _text,
        ],
      },
      'properties/n/oneOf/1/properties/a~1b': _object({
        'n': {
          'oneOf': [
            {'type': 'null'},
            item,
          ],
        },
      }),
      'anyOf/0': {
        'anyOf': [
          _object({'z': _text}),
          _text,
        ],
      },
      'oneOf/0': {
        'oneOf': [
          {
            'allOf': [
              _object({'z': _text}),
              _object({'y': _text}),
            ],
          },
          _text,
        ],
      },
    };
    for (final MapEntry(key: position, value: holder) in holders.entries) {
      final other = _object({
        'same': {r'$ref': '#/components/schemas/Holder/$position'},
      });
      for (final schemas in [
        _parse({'Holder': holder, 'Other': other}),
        _parse({'Other': other, 'Holder': holder}),
      ]) {
        final classes = {
          for (final schema in schemas.values)
            if (schema case ObjectSchema(properties: [final property]))
              if (property.specName == 'c') schema.name,
        };
        final expected =
            position == 'oneOf/0' || position == 'anyOf/0'
                ? (schemas['Holder']! as OneOfSchema).variants.first.name
                : classes.single;
        expect(
          _property(schemas['Other']!, 'same').name,
          expected,
          reason: position,
        );
      }
    }
  });

  test('a composition refers back to its component at any depth', () async {
    final generated = await generateFixture('inline_schemas.yaml');
    for (final file in ['node_nested', 'node_nested_all']) {
      final source = generated.files['models/$file.dart']!;
      expect(source, contains('final String name;'), reason: file);
      expect(source, contains('final String? extra;'), reason: file);
    }
  });

  test('a parameter two operations share has a model for each', () {
    Json operation(String id) => {
      'get': {
        'operationId': id,
        'parameters': [
          {r'$ref': '#/components/parameters/Filter'},
        ],
        'responses': {
          '204': {'description': 'ok'},
        },
      },
    };
    final schemas =
        const OpenApiParser().parse({
          'openapi': '3.1.0',
          'info': {'title': 't', 'version': '1'},
          'paths': {'/a': operation('getA'), '/b': operation('getB')},
          'components': {
            'parameters': {
              'Filter': {
                'name': 'filter',
                'in': 'query',
                'schema': {
                  'allOf': [
                    _object({
                      'state': {
                        'type': 'string',
                        'enum': ['a', 'b'],
                      },
                    }),
                    _object({'k': _text}),
                  ],
                },
              },
            },
          },
        }, const SourceMap.empty()).schemas;
    expect(schemas.values.whereType<EnumSchema>(), hasLength(2));
  });

  test(
    'allOf members that redeclare an object with more are reported',
    () async {
      final generated = await generateFixture('inline_redeclared.yaml');
      expect(generated.warnings, [contains('meta')]);
      expect(generated.files.keys, isNot(contains('models/child_meta2.dart')));
    },
  );

  test('a list variant does not repeat the name of its union', () async {
    final generated = await generateFixture('inline_schemas.yaml');
    expect(generated.warnings, isEmpty);
    expect(
      generated.files['models/shape.dart'],
      contains('final class ShapeVariant1list extends Shape {'),
    );
  });
}

import 'package:dart_openapi_generator/src/model/all_of_flattening.dart';
import 'package:dart_openapi_generator/src/model/openapi_parse_exception.dart';
import 'package:dart_openapi_generator/src/model/schema_object.dart';
import 'package:dart_openapi_generator/src/parser/ref_resolver.dart';
import 'package:dart_openapi_generator/src/parser/schema_parser.dart';
import 'package:dart_openapi_generator/src/parser/source_map.dart';
import 'package:test/test.dart';

SchemaObject _parse(Map<String, dynamic> raw, {String version = '3.1.0'}) {
  const sourceMap = SourceMap.empty();
  return SchemaParser(
    sourceMap,
    RefResolver({}, sourceMap),
    specVersion: version,
  ).parse(raw, '#');
}

Object? _extras(Map<String, Object?> patterns, {Object? additional}) =>
    (_parse({
              'type': 'object',
              'patternProperties': patterns,
              if (additional != null) 'additionalProperties': additional,
            })
            as ObjectSchema)
        .additionalProperties;

Matcher _primitive(String type, {bool isNullable = false}) =>
    isA<PrimitiveSchema>()
        .having((s) => s.primitiveType, 'primitiveType', type)
        .having((s) => s.isNullable, 'isNullable', isNullable);

void main() {
  const text = {'type': 'string'};
  const integer = {'type': 'integer'};

  test('one pattern types the values', () {
    expect(_extras({'^x-': text}), _primitive('string'));
    expect(_extras({'^x-': text}, additional: false), _primitive('string'));
  });

  test('patterns of one type share it', () {
    expect(
      _extras({
        '^x-': {'type': 'string', 'maxLength': 3},
        '^y-': {
          'type': 'string',
          'enum': ['a'],
        },
      }, additional: text),
      _primitive('string'),
    );
    expect(
      _extras({
        '^x-': {
          'enum': ['a'],
        },
        '^y-': {
          'enum': ['b'],
        },
      }),
      _primitive('string'),
    );
  });

  test('a nullable pattern makes the values nullable', () {
    final nullable = _primitive('string', isNullable: true);
    expect(
      _extras({
        '^x-': text,
        '^y-': {
          'type': ['string', 'null'],
        },
      }),
      nullable,
    );
    expect(
      _extras({
        '^x-': text,
        '^y-': {'type': 'null'},
      }),
      nullable,
    );
  });

  test('patterns of different types are a union', () {
    expect(
      _extras({'^x-': text}, additional: integer),
      isA<OneOfSchema>().having((s) => s.variants, 'variants', [
        _primitive('string'),
        _primitive('integer'),
      ]),
    );
    expect(
      _extras({
        '^x-': integer,
        '^y-': {'type': 'number'},
      }),
      _primitive(numericPrimitiveType),
    );
  });

  test('a plain number keeps its precision beside a double', () {
    const plain = {'type': 'number'};
    const formatted = {'type': 'number', 'format': 'double'};
    const constants = {
      'type': 'number',
      'enum': [9007199254740993],
    };
    for (final patterns in [
      {'^a-': plain, '^b-': formatted},
      {'^a-': formatted, '^b-': plain},
      {'^a-': constants, '^b-': formatted},
      {'^a-': formatted, '^b-': constants},
    ]) {
      expect(
        _extras(patterns),
        isA<PrimitiveSchema>().having((s) => s.format, 'format', isNull),
      );
    }
    expect(
      _extras({'^a-': formatted, '^b-': formatted}),
      isA<PrimitiveSchema>().having((s) => s.format, 'format', 'double'),
    );
  });

  test('a plain number keeps its precision in arrays and maps too', () {
    const plain = {'type': 'number'};
    const formatted = {'type': 'number', 'format': 'double'};
    Map<String, Object?> nested(Map<String, Object?> number) => {
      'type': 'array',
      'items': {
        'type': ['object', 'null'],
        'additionalProperties': {'type': 'array', 'items': number},
      },
    };
    String? formatOf(Object? extras) {
      final map = (extras as ArraySchema).items as ObjectSchema;
      expect(map.isNullable, isTrue);
      final numbers = map.additionalProperties as ArraySchema;
      return (numbers.items as PrimitiveSchema).format;
    }

    for (final (first, second) in [(plain, formatted), (formatted, plain)]) {
      expect(
        formatOf(_extras({'^a-': nested(first), '^b-': nested(second)})),
        isNull,
      );
    }
    expect(
      formatOf(_extras({'^a-': nested(formatted), '^b-': nested(formatted)})),
      'double',
    );
  });

  test('deeply nested patterns are compared in linear space', () {
    Map<String, Object?> nested(Map<String, Object?> schema) {
      for (var i = 0; i < 60; i++) {
        schema = {'type': 'array', 'items': schema};
      }
      return schema;
    }

    expect(
      _extras({'^a-': nested(text), '^b-': nested(text)}),
      isA<ArraySchema>(),
    );
    expect(
      _extras({'^a-': nested(text), '^b-': nested(integer)}),
      isA<OneOfSchema>(),
    );
  });

  test('inline enums count as their wire value, except in a class', () {
    Map<String, Object?> constant(String value) => {
      'type': 'string',
      'enum': [value],
    };
    Map<String, Object?> list(Object? items) => {
      'type': 'array',
      'items': items,
    };
    expect(
      _extras({'^a-': list(constant('a')), '^b-': list(constant('b'))}),
      isA<ArraySchema>().having((s) => s.items, 'items', _primitive('string')),
    );
    // Each class has an enum of its own.
    Map<String, Object?> object(String value) => {
      'type': 'object',
      'properties': {'kinds': list(constant(value))},
    };
    expect(
      _extras({'^a-': object('a'), '^b-': object('b')}),
      isA<OneOfSchema>(),
    );
    expect(
      _extras({'^a-': object('a'), '^b-': object('a')}),
      isA<ObjectSchema>().having(
        (s) => (s.properties.single.schema as ArraySchema).items,
        'items',
        isA<EnumSchema>(),
      ),
    );
  });

  test('an integer and a decimal stay apart', () {
    expect(
      _extras({
        '^i-': integer,
        '^d-': {'type': 'number', 'format': 'decimal'},
      }),
      isA<OneOfSchema>(),
    );
  });

  test('unions with different discriminator mappings stay apart', () {
    const sourceMap = SourceMap.empty();
    Object? extras(List<Map<String, String>> mappings) {
      final pet = {
        'type': 'object',
        'required': ['kind'],
        'properties': {'kind': text},
      };
      final schema = SchemaParser(
        sourceMap,
        RefResolver({
          'components': {
            'schemas': {'Cat': pet, 'Dog': pet},
          },
        }, sourceMap),
        specVersion: '3.1.0',
      ).parse({
        'type': 'object',
        'patternProperties': {
          for (final (i, mapping) in mappings.indexed)
            '^$i-': {
              'oneOf': [
                {r'$ref': '#/components/schemas/Cat'},
                {r'$ref': '#/components/schemas/Dog'},
              ],
              'discriminator': {'propertyName': 'kind', 'mapping': mapping},
            },
        },
      }, '#');
      return (schema as ObjectSchema).additionalProperties;
    }

    const cat = '#/components/schemas/Cat';
    const dog = '#/components/schemas/Dog';
    Matcher variants(Matcher first) =>
        isA<OneOfSchema>().having((s) => s.variants.first, 'first', first);
    expect(
      extras([
        {'cat-v1': cat, 'dog': dog},
        {'cat-v2': cat, 'dog': dog},
      ]),
      variants(isA<OneOfSchema>()),
    );
    // The order of the entries does not matter.
    expect(
      extras([
        {'cat': cat, 'dog': dog},
        {'dog': dog, 'cat': cat},
      ]),
      variants(isA<ObjectSchema>()),
    );
  });

  group('allOf members', () {
    Object? merged(List<Map<String, Object?>> members) =>
        flattenAllOf(
          _parse({'allOf': members}) as AllOfSchema,
        ).additionalProperties;
    const strings = {
      'type': 'object',
      'patternProperties': {'^s-': text},
    };
    const integers = {
      'type': 'object',
      'patternProperties': {'^n-': integer},
    };

    test('combine their patterns, nested ones too', () {
      final union = isA<OneOfSchema>().having((s) => s.variants, 'variants', [
        _primitive('string'),
        _primitive('integer'),
      ]);
      expect(merged([strings, integers]), union);
      expect(
        merged([
          strings,
          {
            'allOf': [
              {'type': 'object'},
              integers,
            ],
          },
        ]),
        union,
      );
      expect(merged([strings, strings]), _primitive('string'));
    });

    test('keep a typed additionalProperties, which covers every key', () {
      final typed = {'type': 'object', 'additionalProperties': integer};
      expect(merged([strings, typed]), _primitive('integer'));
      expect(merged([typed, strings]), _primitive('integer'));
    });

    test('keep a covering type the patterns share, in a nested allOf', () {
      const sourceMap = SourceMap.empty();
      const ref = {r'$ref': '#/components/schemas/Text'};
      final schema = SchemaParser(
        sourceMap,
        RefResolver({
          'components': {
            'schemas': {'Text': text},
          },
        }, sourceMap),
        specVersion: '3.1.0',
      ).parse({
        'allOf': [
          {
            'allOf': [
              {
                'type': 'object',
                'patternProperties': {'^s-': ref},
              },
              {'type': 'object', 'additionalProperties': ref},
            ],
          },
          integers,
        ],
      }, '#');
      expect(
        flattenAllOf(schema as AllOfSchema).additionalProperties,
        _primitive('string'),
      );
    });

    test('are untyped when one allows any other key', () {
      // Nothing to combine: the member keeps its plain `true`.
      expect(
        merged([
          {...strings, 'additionalProperties': true},
          {'type': 'object'},
        ]),
        isTrue,
      );
      expect(
        merged([
          strings,
          {'type': 'object', 'additionalProperties': true},
        ]),
        isA<AnySchema>(),
      );
    });
  });

  test('boolean and untyped schemas', () {
    expect(_extras({'^x-': true}), isA<AnySchema>());
    expect(_extras({'^x-': text, '^y-': {}}), isA<AnySchema>());
    expect(_extras({'^x-': text, '^y-': false}), _primitive('string'));
    expect(_extras({'^x-': false}), isNull);
    expect(_extras({'^x-': false}, additional: false), isFalse);
    expect(_extras({'^x-': text}, additional: true), isTrue);
    expect(_extras({}), isNull);
  });

  test('a value that is not a schema is reported at its pattern', () {
    expect(
      () => _extras({'^a/b': 3}),
      throwsA(
        isA<OpenApiParseException>().having(
          (e) => e.jsonPointer,
          'jsonPointer',
          '#/patternProperties/^a~1b',
        ),
      ),
    );
  });

  test('OpenAPI 3.0 has no patternProperties', () {
    final schema = _parse({
      'type': 'object',
      'patternProperties': {'^x-': text},
    }, version: '3.0.3');
    expect((schema as ObjectSchema).additionalProperties, isNull);
  });
}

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

import 'package:dart_openapi_generator/src/model/schema_object.dart';
import 'package:dart_openapi_generator/src/parser/ref_resolver.dart';
import 'package:dart_openapi_generator/src/parser/schema_parser.dart';
import 'package:dart_openapi_generator/src/parser/source_map.dart';
import 'package:test/test.dart';

SchemaObject _parse(Map<String, dynamic> raw) {
  const sourceMap = SourceMap.empty();
  return SchemaParser(sourceMap, RefResolver({}, sourceMap)).parse(raw, '#');
}

void main() {
  group('untyped schemas', () {
    test('an empty schema is AnySchema', () {
      expect(_parse({}), isA<AnySchema>());
    });

    test('a schema with only annotations is AnySchema', () {
      final schema = _parse({'title': 'Meta', 'description': 'Any value'});
      expect(schema, isA<AnySchema>());
      expect(schema.description, 'Any value');
    });

    test('a schema with only "not" is AnySchema', () {
      expect(
        _parse({
          'not': {'type': 'string'},
        }),
        isA<AnySchema>(),
      );
    });

    test('a named untyped schema keeps its name', () {
      const sourceMap = SourceMap.empty();
      final parser = SchemaParser(sourceMap, RefResolver({}, sourceMap));
      expect(parser.parse({}, '#', name: 'Anything').name, 'Anything');
    });

    test('implicit objects stay objects', () {
      expect(
        _parse({
          'properties': {
            'a': {'type': 'string'},
          },
        }),
        isA<ObjectSchema>(),
      );
      expect(_parse({'additionalProperties': true}), isA<ObjectSchema>());
      expect(_parse({'type': 'object'}), isA<ObjectSchema>());
      expect(
        _parse({
          'required': ['a'],
        }),
        isA<ObjectSchema>(),
      );
    });

    test('an untyped property is AnySchema', () {
      final schema =
          _parse({
                'type': 'object',
                'properties': {'value': <String, dynamic>{}},
              })
              as ObjectSchema;
      expect(schema.properties.single.schema, isA<AnySchema>());
    });
  });
}

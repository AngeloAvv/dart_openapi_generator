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

    test('an allOf of only an untyped member stays untyped', () {
      final schema = _parse({
        'allOf': [{}],
      });
      expect(isUntypedSchema(schema), isTrue);
    });

    test(
      'an allOf beside siblings keeps them and drops the untyped member',
      () {
        const sourceMap = SourceMap.empty();
        final parser = SchemaParser(sourceMap, RefResolver({}, sourceMap));
        final schema = parser.parse(
          {
            'allOf': [{}],
            'properties': {
              'id': {'type': 'integer'},
            },
            'required': ['id'],
          },
          '#',
          name: 'Box',
        );
        expect(isUntypedSchema(schema), isFalse);
        final members = (schema as AllOfSchema).schemas;
        expect(members, hasLength(1));
        final box = members.single as ObjectSchema;
        expect(box.properties.map((p) => p.specName), ['id']);
        expect(box.required, ['id']);
      },
    );

    test('an allOf of only untyped members is untyped', () {
      const sourceMap = SourceMap.empty();
      final schema = SchemaParser(sourceMap, RefResolver({}, sourceMap)).parse(
        {
          'allOf': [<String, dynamic>{}, <String, dynamic>{}],
        },
        '#',
        name: 'Both',
      );
      expect(isUntypedSchema(schema), isTrue);
    });

    for (final sibling
        in <String, Object>{
          'type': 'object',
          'additionalProperties': false,
          'additionalProperties ': true,
          'properties': <String, dynamic>{},
          'required': <String>[],
        }.entries) {
      test(
        'an untyped allOf beside "${sibling.key.trim()}" stays an object',
        () {
          const sourceMap = SourceMap.empty();
          final schema = SchemaParser(
            sourceMap,
            RefResolver({}, sourceMap),
          ).parse(
            {
              'allOf': [<String, dynamic>{}],
              sibling.key.trim(): sibling.value,
            },
            '#',
            name: 'Box',
          );
          expect(isUntypedSchema(schema), isFalse);
          expect((schema as AllOfSchema).schemas.single, isA<ObjectSchema>());
        },
      );
    }

    for (final type in const [
      ['object'],
      ['object', 'null'],
    ]) {
      test('an untyped allOf beside type $type stays an object', () {
        const sourceMap = SourceMap.empty();
        final schema = SchemaParser(
          sourceMap,
          RefResolver({}, sourceMap),
        ).parse(
          {
            'type': type,
            'allOf': [<String, dynamic>{}],
          },
          '#',
          name: 'Box',
        );
        expect(isUntypedSchema(schema), isFalse);
        expect((schema as AllOfSchema).schemas.single, isA<ObjectSchema>());
        expect(schema.isNullable, type.contains('null'));
      });
    }

    test('an untyped allOf alone stays untyped', () {
      const sourceMap = SourceMap.empty();
      final schema = SchemaParser(sourceMap, RefResolver({}, sourceMap)).parse(
        {
          'allOf': [<String, dynamic>{}],
        },
        '#',
        name: 'Box',
      );
      expect(isUntypedSchema(schema), isTrue);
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

  test('a deep chain of allOf sharing one member is classified at once', () {
    SchemaObject chain = const AnySchema();
    for (var i = 0; i < 64; i++) {
      chain = AllOfSchema(schemas: [chain, chain]);
    }
    expect(isUntypedSchema(chain), isTrue);
  });
}

import 'package:dart_openapi_generator/src/model/schema_object.dart';
import 'package:dart_openapi_generator/src/model/spec_document.dart';
import 'package:dart_openapi_generator/src/parser/openapi_parser.dart';
import 'package:dart_openapi_generator/src/parser/source_map.dart';
import 'package:test/test.dart';

const _filter = {
  'type': 'object',
  'properties': {
    'name': {'type': 'string'},
  },
};

List<ParameterObject> _parse(List<Map<String, dynamic>> parameters) =>
    const OpenApiParser()
        .parse({
          'openapi': '3.0.3',
          'info': {'title': 'Test', 'version': '1.0.0'},
          'paths': {
            '/search': {
              'get': {
                'operationId': 'search',
                'parameters': parameters,
                'responses': {
                  '204': {'description': 'ok'},
                },
              },
            },
          },
          'components': {
            'schemas': {'Filter': _filter},
          },
        }, const SourceMap({}))
        .operations
        .single
        .parameters;

void main() {
  group('OperationParser — parameter content', () {
    test('the schema comes from the media type, which is recorded', () {
      final param =
          _parse([
            {
              'name': 'filter',
              'in': 'query',
              'content': {
                'application/json': {
                  'schema': {r'$ref': '#/components/schemas/Filter'},
                },
              },
            },
          ]).single;

      expect(param.contentMediaType, 'application/json');
      expect(param.schema, isA<ObjectSchema>());
      expect(param.schema.name, 'Filter');
    });

    test('a parameter with a schema has no content media type', () {
      final param =
          _parse([
            {
              'name': 'q',
              'in': 'query',
              'schema': {'type': 'string'},
            },
          ]).single;

      expect(param.contentMediaType, isNull);
    });

    test('a media type without a schema is an untyped string', () {
      final param =
          _parse([
            {
              'name': 'q',
              'in': 'query',
              'content': {'text/plain': <String, dynamic>{}},
            },
          ]).single;

      expect(param.contentMediaType, 'text/plain');
      expect(param.schema, isA<PrimitiveSchema>());
    });
  });
}

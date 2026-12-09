import 'package:dart_openapi_generator/src/parser/openapi_parser.dart';
import 'package:dart_openapi_generator/src/parser/source_map.dart';
import 'package:test/test.dart';

void main() {
  test('allowReserved of a parameter is read, and defaults to false', () {
    final doc = const OpenApiParser().parse({
      'openapi': '3.0.3',
      'info': {'title': 'Test', 'version': '1.0.0'},
      'paths': {
        '/search': {
          'get': {
            'operationId': 'search',
            'parameters': [
              {
                'name': 'q',
                'in': 'query',
                'allowReserved': true,
                'schema': {'type': 'string'},
              },
              {
                'name': 'plain',
                'in': 'query',
                'schema': {'type': 'string'},
              },
            ],
            'responses': {
              '200': {'description': 'ok'},
            },
          },
        },
      },
    }, const SourceMap({}));

    final params = doc.operations.single.parameters;
    expect(params.map((p) => p.allowReserved), [isTrue, isFalse]);
  });
}

import 'package:dart_openapi_generator/src/parser/openapi_parser.dart';
import 'package:dart_openapi_generator/src/parser/source_map.dart';
import 'package:test/test.dart';

Map<String, Object?> _operation(String? id) => {
  if (id != null) 'operationId': id,
  'responses': {
    '200': {
      'description': 'ok',
      'content': {
        'application/json': {
          'schema': {
            'type': 'object',
            'properties': {
              'x': {'type': 'string'},
            },
          },
        },
      },
    },
  },
};

void main() {
  test('operations sharing an operationId get distinct inline schemas', () {
    final document = const OpenApiParser().parse({
      'openapi': '3.0.3',
      'info': {'title': 'Test', 'version': '1.0.0'},
      'paths': {
        '/a': {'get': _operation('getThing')},
        '/b': {'get': _operation('getThing')},
        '/c': {'get': _operation('getThing')},
      },
    }, const SourceMap({}));

    expect(document.schemas.keys, [
      'GetThingResponse',
      'GetThing_2_Response',
      'GetThing_3_Response',
    ]);
    expect(
      document.operations.map((op) => op.operationId),
      everyElement('getThing'),
    );
  });

  test('operations without an operationId are named after method and path', () {
    final document = const OpenApiParser().parse({
      'openapi': '3.0.3',
      'info': {'title': 'Test', 'version': '1.0.0'},
      'paths': {
        '/a': {'get': _operation(null)},
        '/a/': {'get': _operation(null)},
      },
    }, const SourceMap({}));

    expect(document.schemas.keys, ['GetAResponse', 'GetA_2_Response']);
  });
}

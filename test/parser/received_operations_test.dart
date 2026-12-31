import 'package:dart_openapi_generator/src/layout/one_of_plan.dart';
import 'package:dart_openapi_generator/src/model/openapi_parse_exception.dart';
import 'package:dart_openapi_generator/src/model/spec_document.dart';
import 'package:dart_openapi_generator/src/parser/openapi_parser.dart';
import 'package:dart_openapi_generator/src/parser/source_map.dart';
import 'package:test/test.dart';

Map<String, dynamic> _content(Map<String, Object?> properties) => {
  'content': {
    'application/json': {
      'schema': {'type': 'object', 'properties': properties},
    },
  },
};

const _text = {'type': 'string'};

Map<String, dynamic> _post(
  Map<String, Object?> properties, {
  Map<String, Object?> extra = const {},
}) => {
  'post': {'requestBody': _content(properties), ...extra},
};

SpecDocument _parse(Map<String, dynamic> spec, {String version = '3.1.0'}) =>
    const OpenApiParser().parse({
      'openapi': version,
      'info': {'title': 'T', 'version': '1'},
      ...spec,
    }, const SourceMap.empty());

void main() {
  test('a document may have only webhooks', () {
    final document = _parse({
      'webhooks': {
        'new-pet': _post({'name': _text}),
      },
    });
    expect(document.schemas.keys, ['NewPetRequest']);
    expect(document.operations, isEmpty);
    expect(document.receivedOperations.single.method, 'post');
  });

  test('webhooks are not a keyword of OpenAPI 3.0, callbacks are', () {
    final document = _parse({
      'webhooks': {
        'newPet': _post({'name': _text}),
      },
      'paths': {
        '/a': _post(
          {},
          extra: {
            'operationId': 'a',
            'callbacks': {
              'done': {
                r'{$request.query.url}': _post({'ok': _text}),
              },
            },
          },
        ),
      },
    }, version: '3.0.3');
    expect(document.schemas.keys, ['ARequest', 'DoneRequest']);
  });

  test('callbacks with one name are numbered', () {
    Map<String, dynamic> operation(String id, String property) => _post(
      {},
      extra: {
        'operationId': id,
        'callbacks': {
          'done': {
            r'{$request.query.url}': _post({property: _text}),
          },
        },
      },
    );
    final document = _parse({
      'paths': {'/a': operation('a', 'x'), '/b': operation('b', 'y')},
    });
    expect(document.receivedOperations.map((o) => o.baseName), [
      'Done',
      'Done_2_',
    ]);
    expect(document.schemas.keys, contains('Done_2_Request'));
  });

  test('a webhook never renames an inline schema of a component', () {
    final document = _parse({
      'webhooks': {
        'pet': _post({'name': _text}),
      },
      'components': {
        'schemas': {
          'Pet': {
            'type': 'object',
            'properties': {
              'request': {
                'type': 'object',
                'properties': {'id': _text},
              },
            },
          },
        },
      },
    });
    expect(
      document.schemas.keys,
      unorderedEquals(['Pet', 'PetRequest', 'Pet_2_Request']),
    );
  });

  test('a webhook never renames a branch of a union', () {
    final document = _parse({
      'webhooks': {
        'foo': _post({'name': _text}),
      },
      'components': {
        'schemas': {
          'Request': {
            'type': 'string',
            'enum': ['a', 'b'],
          },
          'Foo': {
            'oneOf': [
              {r'$ref': '#/components/schemas/Request'},
              {'type': 'integer'},
            ],
          },
        },
      },
    });
    expect(
      OneOfPlan.build(document).synthesizedSpecNames.keys,
      contains('FooRequest'),
    );
    expect(document.schemas.keys, contains('Foo_2_Request'));
  });

  for (final method in ['post', 'get']) {
    test('each response and media type of a $method has a model', () {
      final document = _parse({
        'webhooks': {
          'pet': {
            method: {
              'requestBody': {
                'content': {
                  ..._content({'a': _text})['content'] as Map,
                  'application/x-www-form-urlencoded': {
                    'schema': {
                      'type': 'object',
                      'properties': {'b': _text},
                    },
                  },
                },
              },
              'responses': {
                '200': _content({'c': _text}),
                '201': _content({'d': _text}),
                '400': _content({'e': _text}),
              },
            },
          },
        },
      });
      expect(
        document.schemas.keys,
        unorderedEquals([
          'PetRequest',
          'PetFormRequest',
          'PetResponse',
          'PetStatus201Response',
          'PetStatus400Response',
        ]),
      );
    });
  }

  test('a broken reference in a webhook is an error', () {
    expect(
      () => _parse({
        'webhooks': {
          'pet': {r'$ref': '#/components/pathItems/Missing'},
        },
      }),
      throwsA(isA<OpenApiParseException>()),
    );
  });
}

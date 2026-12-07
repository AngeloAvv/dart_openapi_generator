import 'package:dart_openapi_generator/src/model/openapi_parse_exception.dart';
import 'package:dart_openapi_generator/src/model/schema_object.dart';
import 'package:dart_openapi_generator/src/model/spec_document.dart';
import 'package:dart_openapi_generator/src/parser/openapi_parser.dart';
import 'package:dart_openapi_generator/src/parser/source_map.dart';
import 'package:test/test.dart';

const _itemSchema = {
  'type': 'object',
  'required': ['id'],
  'properties': {
    'id': {'type': 'string'},
  },
};

SpecDocument _parse({
  Map<String, dynamic> paths = const {},
  Map<String, dynamic> components = const {},
  String version = '3.1.0',
}) => const OpenApiParser().parse({
  'openapi': version,
  'info': {'title': 'Test', 'version': '1.0.0'},
  'paths': paths,
  'components': {
    'schemas': {'Item': _itemSchema},
    ...components,
  },
}, const SourceMap({}));

Map<String, dynamic> _ref(String pointer) => {r'$ref': pointer};

void main() {
  group('request body \$ref', () {
    final components = {
      'requestBodies': {
        'ItemBody': {
          'required': true,
          'description': 'The item.',
          'content': {
            'application/json': {'schema': _ref('#/components/schemas/Item')},
          },
        },
        'Alias': _ref('#/components/requestBodies/ItemBody'),
      },
    };

    OperationItem create(String ref) =>
        _parse(
          components: components,
          paths: {
            '/items': {
              'post': {
                'operationId': 'createItem',
                'requestBody': _ref(ref),
                'responses': {
                  '201': {'description': 'created'},
                },
              },
            },
          },
        ).operations.single;

    test('is resolved like the inline request body', () {
      final body = create('#/components/requestBodies/ItemBody').requestBody!;
      expect(body.required, isTrue);
      expect(body.description, 'The item.');
      expect(body.mediaType, 'application/json');
      expect(body.schema?.name, 'Item');
    });

    test('follows a chain of references', () {
      final body = create('#/components/requestBodies/Alias').requestBody!;
      expect(body.required, isTrue);
      expect(body.schema?.name, 'Item');
    });

    test('a circular chain fails with the pointer', () {
      expect(
        () => _parse(
          components: {
            'requestBodies': {
              'A': _ref('#/components/requestBodies/B'),
              'B': _ref('#/components/requestBodies/A'),
            },
          },
          paths: {
            '/items': {
              'post': {
                'requestBody': _ref('#/components/requestBodies/A'),
                'responses': <String, dynamic>{},
              },
            },
          },
        ),
        throwsA(isA<OpenApiParseException>()),
      );
    });
  });

  group('response \$ref', () {
    final components = {
      'responses': {
        'ItemResponse': {
          'description': 'created',
          'content': {
            'application/json': {'schema': _ref('#/components/schemas/Item')},
          },
        },
        'Alias': _ref('#/components/responses/ItemResponse'),
      },
    };

    OperationItem create(String ref) =>
        _parse(
          components: components,
          paths: {
            '/items': {
              'post': {
                'operationId': 'createItem',
                'responses': {'201': _ref(ref)},
              },
            },
          },
        ).operations.single;

    test('is resolved like the inline response', () {
      final response =
          create('#/components/responses/ItemResponse').responses['201']!;
      expect(response.statusCode, '201');
      expect(response.description, 'created');
      expect(response.mediaType, 'application/json');
      expect(response.schema?.name, 'Item');
    });

    test('a description next to the \$ref wins over the target one', () {
      final response =
          _parse(
            components: components,
            paths: {
              '/items': {
                'post': {
                  'operationId': 'createItem',
                  'responses': {
                    '201': {
                      r'$ref': '#/components/responses/Alias',
                      'description': 'The created item.',
                    },
                  },
                },
              },
            },
          ).operations.single.responses['201']!;
      expect(response.description, 'The created item.');
      expect(response.schema?.name, 'Item');
    });

    test('follows a chain of references', () {
      final response = create('#/components/responses/Alias').responses['201']!;
      expect(response.schema?.name, 'Item');
    });

    test('a missing target fails with the pointer', () {
      expect(
        () => create('#/components/responses/Nope'),
        throwsA(
          isA<OpenApiParseException>().having(
            (e) => e.jsonPointer,
            'jsonPointer',
            '#/paths/~1items/post/responses/201',
          ),
        ),
      );
    });

    test(
      'an inline object schema in a referenced response is still hoisted',
      () {
        final doc = _parse(
          components: {
            'responses': {
              'Inline': {
                'description': 'ok',
                'content': {
                  'application/json': {'schema': _itemSchema},
                },
              },
            },
          },
          paths: {
            '/items': {
              'get': {
                'operationId': 'getItem',
                'responses': {'200': _ref('#/components/responses/Inline')},
              },
            },
          },
        );
        expect(
          doc.operations.single.responses['200']!.schema,
          isA<ObjectSchema>(),
        );
        expect(doc.schemas, contains('GetItemResponse'));
      },
    );
  });

  group('path item \$ref', () {
    final health = {
      'parameters': [
        {
          'name': 'verbose',
          'in': 'query',
          'schema': {'type': 'boolean'},
        },
      ],
      'get': {
        'operationId': 'getHealth',
        'responses': {
          '204': {'description': 'ok'},
        },
      },
    };

    test('a components/pathItems reference yields its operations', () {
      final doc = _parse(
        components: {
          'pathItems': {'Health': health},
        },
        paths: {'/health': _ref('#/components/pathItems/Health')},
      );
      final op = doc.operations.single;
      expect(op.path, '/health');
      expect(op.method, 'get');
      expect(op.operationId, 'getHealth');
      expect(op.parameters.map((p) => p.name), ['verbose']);
    });

    test('any local pointer works, chains included', () {
      final doc = _parse(
        paths: {
          '/health': _ref('#/paths/~1status'),
          '/status': _ref('#/paths/~1live'),
          '/live': health,
        },
      );
      expect(
        doc.operations.map((o) => o.path),
        unorderedEquals(['/health', '/status', '/live']),
      );
    });

    group('with sibling fields', () {
      final base = {
        'parameters': [
          {
            'name': 'verbose',
            'in': 'query',
            'schema': {'type': 'boolean'},
          },
        ],
      };
      Map<String, dynamic> op(String id) => {
        'operationId': id,
        'responses': {
          '204': {'description': 'ok'},
        },
      };

      test('a local operation next to the \$ref is kept', () {
        final doc = _parse(
          components: {
            'pathItems': {'Base': base},
          },
          paths: {
            '/health': {
              r'$ref': '#/components/pathItems/Base',
              'get': op('getHealth'),
            },
          },
        );
        final operation = doc.operations.single;
        expect(operation.operationId, 'getHealth');
        expect(operation.parameters.map((p) => p.name), ['verbose']);
      });

      test('operations of both sides are kept; the local one wins a clash', () {
        final doc = _parse(
          components: {
            'pathItems': {
              'Base': {'get': op('referencedGet'), 'put': op('referencedPut')},
            },
          },
          paths: {
            '/health': {
              r'$ref': '#/components/pathItems/Base',
              'get': op('localGet'),
              'post': op('localPost'),
            },
          },
        );
        expect(
          {for (final o in doc.operations) o.method: o.operationId},
          {'get': 'localGet', 'put': 'referencedPut', 'post': 'localPost'},
        );
      });

      test('a local parameter error reports the local pointer', () {
        expect(
          () => _parse(
            components: {
              'pathItems': {'Base': base},
            },
            paths: {
              '/health': {
                r'$ref': '#/components/pathItems/Base',
                'parameters': [
                  {'in': 'query'},
                ],
              },
            },
          ),
          throwsA(
            isA<OpenApiParseException>().having(
              (e) => e.jsonPointer,
              'jsonPointer',
              '#/paths/~1health/parameters/0',
            ),
          ),
        );
      });

      test('a referenced parameter error reports the referenced pointer', () {
        expect(
          () => _parse(
            components: {
              'pathItems': {
                'Base': {
                  'parameters': [
                    {'in': 'query'},
                  ],
                },
              },
            },
            paths: {
              '/health': {
                r'$ref': '#/components/pathItems/Base',
                'get': op('getHealth'),
              },
            },
          ),
          throwsA(
            isA<OpenApiParseException>().having(
              (e) => e.jsonPointer,
              'jsonPointer',
              '#/components/pathItems/Base/parameters/0',
            ),
          ),
        );
      });

      test('an operation error reports the pointer of its own side', () {
        Object? pointerOf(
          Map<String, dynamic> local,
          Map<String, dynamic> ref,
        ) {
          try {
            _parse(
              components: {
                'pathItems': {'Base': ref},
              },
              paths: {
                '/health': {r'$ref': '#/components/pathItems/Base', ...local},
              },
            );
          } on OpenApiParseException catch (e) {
            return e.jsonPointer;
          }
          return null;
        }

        final broken = {
          'parameters': [
            {'in': 'query'},
          ],
          'responses': {
            '204': {'description': 'ok'},
          },
        };
        expect(
          pointerOf({'get': broken}, {}),
          '#/paths/~1health/get/parameters/0',
        );
        expect(
          pointerOf({}, {'get': broken}),
          '#/components/pathItems/Base/get/parameters/0',
        );
      });
    });

    test('an array segment in the pointer resolves', () {
      final doc = const OpenApiParser().parse({
        'openapi': '3.1.0',
        'info': {'title': 'Test', 'version': '1.0.0'},
        'x-path-items': [health],
        'paths': {'/health': _ref('#/x-path-items/0')},
      }, const SourceMap({}));
      expect(doc.operations.single.operationId, 'getHealth');
    });

    test('an encoded percent sign is decoded only once', () {
      final ops =
          _parse(
            components: {
              'pathItems': {
                'P%41': {
                  'get': {
                    'operationId': 'literalPercent',
                    'responses': {
                      '200': {'description': 'ok'},
                    },
                  },
                },
              },
            },
            paths: {'/a': _ref('#/components/pathItems/P%2541')},
          ).operations;
      expect(ops.single.operationId, 'literalPercent');
    });

    test('a percent-encoded \$ref is reported at its decoded pointer', () {
      expect(
        () => _parse(
          components: {
            'pathItems': {'A': _ref('#/components/pathItems/%41')},
          },
          paths: {'/a': _ref('#/components/pathItems/A')},
        ),
        throwsA(
          isA<OpenApiParseException>().having(
            (e) => e.jsonPointer,
            'jsonPointer',
            '#/components/pathItems/A',
          ),
        ),
      );
    });

    test('a circular chain fails', () {
      expect(
        () => _parse(
          paths: {'/a': _ref('#/paths/~1b'), '/b': _ref('#/paths/~1a')},
        ),
        throwsA(isA<OpenApiParseException>()),
      );
    });
  });
}

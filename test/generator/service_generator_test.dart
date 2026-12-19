import 'package:dart_openapi_generator/src/generator/service_generator.dart';
import 'package:dart_openapi_generator/src/layout/model_layout.dart';
import 'package:dart_openapi_generator/src/model/schema_object.dart';
import 'package:dart_openapi_generator/src/model/spec_document.dart';
import 'package:dart_openapi_generator/src/name_registry/name_registry.dart';
import 'package:test/test.dart';

// ---------------------------------------------------------------------------
// Fixture helpers
// ---------------------------------------------------------------------------

SpecDocument _makeDoc({List<OperationItem> operations = const []}) =>
    SpecDocument(
      specVersion: '3.0.3',
      title: 'Test',
      baseUrl: 'https://api.example.com',
      schemas: const {},
      operations: operations,
      securitySchemes: const {},
    );

/// Build a [SpecDocument] with both a schemas map and operations list.
/// Required when the NameRegistry must resolve named schema types.
SpecDocument _makeDocWithSchemas({
  Map<String, SchemaObject> schemas = const {},
  List<OperationItem> operations = const [],
}) => SpecDocument(
  specVersion: '3.0.3',
  title: 'Test',
  baseUrl: 'https://api.example.com',
  schemas: schemas,
  operations: operations,
  securitySchemes: const {},
);

ServiceGenerator _makeGen(SpecDocument doc, {List<String>? warnings}) {
  final registry = buildNameRegistry(doc);
  return ServiceGenerator(
    registry,
    ModelLayout.build(doc, registry),
    onWarning: warnings?.add,
  );
}

String _source(SpecDocument doc, String filename, {List<String>? warnings}) {
  final result = _makeGen(doc, warnings: warnings).generate(doc);
  return result[filename] ??
      (throw StateError('File not found: $filename. Got: ${result.keys}'));
}

String _compact(String source) => source
    .replaceAll(RegExp(r'\s+'), '')
    .replaceAll(RegExp(r',(?=[)\]}])'), '');

const _strSchema = PrimitiveSchema(primitiveType: 'string');
const _intSchema = PrimitiveSchema(primitiveType: 'integer');

const _ok200 = ResponseObject(
  statusCode: '200',
  schema: PrimitiveSchema(primitiveType: 'string'),
);

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

SchemaObject _wrappedList(bool nullable) {
  SchemaObject wrap(SchemaObject schema) => AllOfSchema(
    schemas: [
      AllOfSchema(isNullable: nullable, schemas: [schema]),
    ],
  );
  return wrap(
    ArraySchema(items: wrap(const PrimitiveSchema(primitiveType: 'string'))),
  );
}

void main() {
  // -------------------------------------------------------------------------
  // tag → file mapping, class structure
  // -------------------------------------------------------------------------
  group('ServiceGenerator — tag-to-file mapping and class structure', () {
    test('single tagged operation → services/user_api.dart in result map', () {
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/users',
            method: 'get',
            operationId: 'listUsers',
            tags: ['user'],
            parameters: [],
            responses: {'200': _ok200},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      final result = _makeGen(doc).generate(doc);
      expect(result.containsKey('services/user_api.dart'), isTrue);
    });

    test('file contains class UserApi', () {
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/users',
            method: 'get',
            operationId: 'listUsers',
            tags: ['user'],
            parameters: [],
            responses: {'200': _ok200},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      final src = _source(doc, 'services/user_api.dart');
      expect(src, contains('class UserApi'));
    });

    test('file contains const UserApi(this._dio) constructor', () {
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/users',
            method: 'get',
            operationId: 'listUsers',
            tags: ['user'],
            parameters: [],
            responses: {'200': _ok200},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      final src = _source(doc, 'services/user_api.dart');
      expect(src, contains('const UserApi(this._dio)'));
    });

    test('file contains final Dio _dio field', () {
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/users',
            method: 'get',
            operationId: 'listUsers',
            tags: ['user'],
            parameters: [],
            responses: {'200': _ok200},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      final src = _source(doc, 'services/user_api.dart');
      expect(src, contains('final dio_.Dio _dio'));
    });

    test(
      'untagged operation (tags: []) → services/default_api.dart, class DefaultApi',
      () {
        final doc = _makeDoc(
          operations: [
            const OperationItem(
              path: '/ping',
              method: 'get',
              operationId: 'ping',
              tags: [],
              parameters: [],
              responses: {'200': _ok200},
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        final result = _makeGen(doc).generate(doc);
        expect(result.containsKey('services/default_api.dart'), isTrue);
        final src = result['services/default_api.dart']!;
        expect(src, contains('class DefaultApi'));
      },
    );

    test('file starts with GENERATED CODE header', () {
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/items',
            method: 'get',
            operationId: 'listItems',
            tags: ['item'],
            parameters: [],
            responses: {'200': _ok200},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      final src = _source(doc, 'services/item_api.dart');
      expect(src, startsWith('// GENERATED CODE - DO NOT MODIFY BY HAND'));
    });
  });

  // -------------------------------------------------------------------------
  // method naming
  // -------------------------------------------------------------------------
  group('ServiceGenerator — method naming', () {
    test('operationId "getUser" → method name getUser', () {
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/users/{id}',
            method: 'get',
            operationId: 'getUser',
            tags: ['user'],
            parameters: [
              ParameterObject(
                name: 'id',
                location: 'path',
                required: true,
                schema: _strSchema,
              ),
            ],
            responses: {'200': _ok200},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      final src = _source(doc, 'services/user_api.dart');
      expect(src, contains('getUser('));
    });

    test('no operationId, method=get, path=/users → method name getUsers', () {
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/users',
            method: 'get',
            tags: ['user'],
            parameters: [],
            responses: {'200': _ok200},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      final src = _source(doc, 'services/user_api.dart');
      expect(src, contains('getUsers('));
    });

    test('reserved-word operationId "get" → method name get_', () {
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/items/{id}',
            method: 'get',
            operationId: 'get',
            tags: ['item'],
            parameters: [
              ParameterObject(
                name: 'id',
                location: 'path',
                required: true,
                schema: _strSchema,
              ),
            ],
            responses: {'200': _ok200},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      final src = _source(doc, 'services/item_api.dart');
      expect(src, contains('get_('));
    });
  });

  // -------------------------------------------------------------------------
  // HTTP verbs and 3.2 additionalMethods
  // -------------------------------------------------------------------------
  group('ServiceGenerator — HTTP verbs and additionalMethods', () {
    OperationItem makeOp(
      String method, {
      List<String> additionalMethods = const [],
      Map<String, List<SecurityRequirement>> additionalMethodSecurity =
          const {},
      List<ServerObject> servers = const [],
      Map<String, List<ServerObject>> additionalMethodServers = const {},
    }) => OperationItem(
      path: '/resource',
      method: method,
      operationId: '${method}Resource',
      tags: ['resource'],
      parameters: const [],
      responses: const {'200': _ok200},
      security: const [],
      additionalMethods: additionalMethods,
      additionalMethodSecurity: additionalMethodSecurity,
      servers: servers,
      additionalMethodServers: additionalMethodServers,
    );

    test('an additional method does not take the servers of the host verb', () {
      final doc = _makeDoc(
        operations: [
          makeOp(
            'get',
            additionalMethods: ['QUERY'],
            servers: const [ServerObject(url: 'https://get.example.com')],
          ),
        ],
      );
      final src = _source(doc, 'services/resource_api.dart');
      expect(src, contains("'https://get.example.com/resource'"));
      expect(src.split('get.example.com'), hasLength(2));
    });

    test('an additional method is sent to its resolved servers', () {
      final doc = _makeDoc(
        operations: [
          makeOp(
            'get',
            additionalMethods: ['QUERY'],
            servers: const [ServerObject(url: 'https://get.example.com')],
            additionalMethodServers: const {
              'QUERY': [ServerObject(url: 'https://query.example.com/')],
            },
          ),
        ],
      );
      final src = _source(doc, 'services/resource_api.dart');
      expect(src, contains("'https://query.example.com/resource'"));
    });

    test('an additional method carries its own security requirements', () {
      final doc = _makeDoc(
        operations: [
          makeOp(
            'get',
            additionalMethods: ['QUERY'],
            additionalMethodSecurity: const {
              'QUERY': [
                SecurityRequirement({'bearer': []}),
              ],
            },
          ),
        ],
      );
      final src = _source(
        doc,
        'services/resource_api.dart',
      ).replaceAll(RegExp(r'\s+'), '');
      expect(src, contains("method:'QUERY'"));
      expect(
        src,
        contains(
          "extra:{'security':const<Map<String,List<String>>>["
          "{'bearer':<String>[]}],...?extra}",
        ),
      );
    });

    test('method=get → source contains _dio.get<', () {
      final doc = _makeDoc(operations: [makeOp('get')]);
      final src = _source(doc, 'services/resource_api.dart');
      expect(src, contains('_dio.get<'));
    });

    test('method=post → source contains _dio.post<', () {
      final doc = _makeDoc(operations: [makeOp('post')]);
      final src = _source(doc, 'services/resource_api.dart');
      expect(src, contains('_dio.post<'));
    });

    test('method=put → source contains _dio.put<', () {
      final doc = _makeDoc(operations: [makeOp('put')]);
      final src = _source(doc, 'services/resource_api.dart');
      expect(src, contains('_dio.put<'));
    });

    test('method=patch → source contains _dio.patch<', () {
      final doc = _makeDoc(operations: [makeOp('patch')]);
      final src = _source(doc, 'services/resource_api.dart');
      expect(src, contains('_dio.patch<'));
    });

    test('method=delete → source contains _dio.delete<', () {
      final doc = _makeDoc(operations: [makeOp('delete')]);
      final src = _source(doc, 'services/resource_api.dart');
      expect(src, contains('_dio.delete<'));
    });

    test('method=head → source contains _dio.head<', () {
      final doc = _makeDoc(operations: [makeOp('head')]);
      final src = _source(doc, 'services/resource_api.dart');
      expect(src, contains('_dio.head<'));
    });

    test(
      'method=options → source contains _dio.request< and method: OPTIONS (Dio has no .options() method)',
      () {
        final doc = _makeDoc(operations: [makeOp('options')]);
        final src = _source(doc, 'services/resource_api.dart');
        // Dio exposes .options as a BaseOptions property, not a callable HTTP
        // method. OPTIONS requests must use _dio.request(method: 'OPTIONS', ...).
        expect(src, contains('_dio.request<'));
        expect(src, contains("method: 'OPTIONS'"));
        expect(src, isNot(contains('_dio.options<')));
      },
    );

    test('method=trace → source contains _dio.request< and method: TRACE', () {
      final doc = _makeDoc(operations: [makeOp('trace')]);
      final src = _source(doc, 'services/resource_api.dart');
      expect(src, contains('_dio.request<'));
      expect(src, contains("method: 'TRACE'"));
    });

    test(
      'additionalMethods: [QUERY] on GET op → source contains _dio.request< and method: QUERY',
      () {
        final warnings = <String>[];
        final doc = _makeDoc(
          operations: [
            makeOp('get', additionalMethods: ['QUERY']),
          ],
        );
        final src = _source(
          doc,
          'services/resource_api.dart',
          warnings: warnings,
        );
        expect(src, contains('_dio.request<'));
        expect(src, contains("method: 'QUERY'"));
      },
    );

    test(
      'two ops with same path both carrying additionalMethods: [QUERY] → stub appears exactly once',
      () {
        final warnings = <String>[];
        final doc = _makeDoc(
          operations: [
            const OperationItem(
              path: '/resource',
              method: 'get',
              operationId: 'getResource',
              tags: ['resource'],
              parameters: [],
              responses: {'200': _ok200},
              security: [],
              additionalMethods: ['QUERY'],
            ),
            const OperationItem(
              path: '/resource',
              method: 'post',
              operationId: 'postResource',
              tags: ['resource'],
              parameters: [],
              responses: {'200': _ok200},
              security: [],
              additionalMethods: ['QUERY'],
            ),
          ],
        );
        final src = _source(
          doc,
          'services/resource_api.dart',
          warnings: warnings,
        );
        // Count occurrences of "method: 'QUERY'" — should be exactly 1
        final count = "method: 'QUERY'".allMatches(src).length;
        expect(
          count,
          equals(1),
          reason: 'QUERY stub should be deduplicated to exactly one occurrence',
        );
      },
    );
  });

  // -------------------------------------------------------------------------
  // path parameter interpolation
  // -------------------------------------------------------------------------
  group('ServiceGenerator — path parameter interpolation', () {
    test(
      'path /users/{id}, one path param → source contains Uri.encodeComponent(id)',
      () {
        final doc = _makeDoc(
          operations: [
            const OperationItem(
              path: '/users/{id}',
              method: 'get',
              operationId: 'getUser',
              tags: ['user'],
              parameters: [
                ParameterObject(
                  name: 'id',
                  location: 'path',
                  required: true,
                  schema: _strSchema,
                ),
              ],
              responses: {'200': _ok200},
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        final src = _source(doc, 'services/user_api.dart');
        expect(src, contains('Uri.encodeComponent(id)'));
      },
    );

    test(
      'path /users/{userId}/posts/{postId} → source contains both Uri.encodeComponent calls',
      () {
        final doc = _makeDoc(
          operations: [
            const OperationItem(
              path: '/users/{userId}/posts/{postId}',
              method: 'get',
              operationId: 'getUserPost',
              tags: ['user'],
              parameters: [
                ParameterObject(
                  name: 'userId',
                  location: 'path',
                  required: true,
                  schema: _strSchema,
                ),
                ParameterObject(
                  name: 'postId',
                  location: 'path',
                  required: true,
                  schema: _strSchema,
                ),
              ],
              responses: {'200': _ok200},
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        final src = _source(doc, 'services/user_api.dart');
        expect(src, contains('Uri.encodeComponent(userId)'));
        expect(src, contains('Uri.encodeComponent(postId)'));
      },
    );

    test(
      'enum path param → source contains Uri.encodeComponent(pose.toJson().toString())',
      () {
        const poseEnum = EnumSchema(
          name: 'PhotoPose',
          enumType: 'string',
          values: ['FRONT', 'BACK'],
        );
        final doc = _makeDocWithSchemas(
          schemas: {'PhotoPose': poseEnum},
          operations: [
            const OperationItem(
              path: '/photos/{pose}',
              method: 'get',
              operationId: 'getPhoto',
              tags: ['photos'],
              parameters: [
                ParameterObject(
                  name: 'pose',
                  location: 'path',
                  required: true,
                  schema: poseEnum,
                ),
              ],
              responses: {'200': _ok200},
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        final src = _source(doc, 'services/photos_api.dart');
        expect(src, contains('Uri.encodeComponent(pose.toJson().toString())'));
      },
    );

    test('int path param → converted before Uri.encodeComponent', () {
      // Regression: Uri.encodeComponent takes a String, so an int parameter
      // used to emit Uri.encodeComponent(id), which does not compile. The only
      // workaround was to declare the parameter as a string in the spec.
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/servicearea/{id}',
            method: 'get',
            operationId: 'getServiceArea',
            tags: ['area'],
            parameters: [
              ParameterObject(
                name: 'id',
                location: 'path',
                required: true,
                schema: _intSchema,
              ),
            ],
            responses: {'200': _ok200},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      final src = _source(doc, 'services/area_api.dart');

      expect(src, contains('int id,'), reason: 'the Dart type stays int');
      expect(src, contains('Uri.encodeComponent(id.toString())'));
    });

    test('bool and double path params are converted too', () {
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/things/{ratio}/{flag}',
            method: 'get',
            operationId: 'getThing',
            tags: ['thing'],
            parameters: [
              ParameterObject(
                name: 'ratio',
                location: 'path',
                required: true,
                schema: PrimitiveSchema(primitiveType: 'number'),
              ),
              ParameterObject(
                name: 'flag',
                location: 'path',
                required: true,
                schema: PrimitiveSchema(primitiveType: 'boolean'),
              ),
            ],
            responses: {'200': _ok200},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      final src = _source(doc, 'services/thing_api.dart');

      expect(src, contains('Uri.encodeComponent(ratio.toString())'));
      expect(src, contains('Uri.encodeComponent(flag.toString())'));
    });

    test('string path param is passed through unchanged', () {
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/users/{id}',
            method: 'get',
            operationId: 'getUser',
            tags: ['user'],
            parameters: [
              ParameterObject(
                name: 'id',
                location: 'path',
                required: true,
                schema: _strSchema,
              ),
            ],
            responses: {'200': _ok200},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      final src = _source(doc, 'services/user_api.dart');

      expect(src, contains('Uri.encodeComponent(id)'));
      expect(src, isNot(contains('id.toString()')));
    });

    test('array path param is joined with commas (simple style)', () {
      final warnings = <String>[];
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/batch/{ids}',
            method: 'get',
            operationId: 'getBatch',
            tags: ['batch'],
            parameters: [
              ParameterObject(
                name: 'ids',
                location: 'path',
                required: true,
                schema: ArraySchema(
                  items: PrimitiveSchema(primitiveType: 'string'),
                ),
              ),
            ],
            responses: {'200': _ok200},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      final src = _source(doc, 'services/batch_api.dart', warnings: warnings);

      expect(
        src,
        contains("ids.map((e) => Uri.encodeComponent(e.toString()))"),
      );
      expect(src, contains("join(',')"));
      expect(warnings, isEmpty);
    });
  });

  // -------------------------------------------------------------------------
  // query parameters
  // -------------------------------------------------------------------------
  group('ServiceGenerator — query parameters', () {
    test(
      'optional query param page → source contains if (page != null) guard',
      () {
        final doc = _makeDoc(
          operations: [
            const OperationItem(
              path: '/items',
              method: 'get',
              operationId: 'listItems',
              tags: ['item'],
              parameters: [
                ParameterObject(
                  name: 'page',
                  location: 'query',
                  required: false,
                  schema: _intSchema,
                ),
              ],
              responses: {'200': _ok200},
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        final src = _source(doc, 'services/item_api.dart');
        expect(src, contains('if (page != null)'));
        expect(src, contains("queryParameters['page'] = page"));
      },
    );

    test('required query param → no null guard in queryParameters map', () {
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/items',
            method: 'get',
            operationId: 'listItems',
            tags: ['item'],
            parameters: [
              ParameterObject(
                name: 'requiredParam',
                location: 'query',
                required: true,
                schema: _strSchema,
              ),
            ],
            responses: {'200': _ok200},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      final src = _source(doc, 'services/item_api.dart');
      // Required param should appear without null guard
      expect(src, contains("'requiredParam': requiredParam"));
      // Should NOT have a null guard for this specific param
      expect(src, isNot(contains('if (requiredParam != null)')));
    });

    test(
      'location=querystring (3.2) → treated same as query, appears in queryParameters map',
      () {
        final doc = _makeDoc(
          operations: [
            const OperationItem(
              path: '/items',
              method: 'get',
              operationId: 'listItems',
              tags: ['item'],
              parameters: [
                ParameterObject(
                  name: 'filter',
                  location: 'querystring',
                  required: false,
                  schema: _strSchema,
                ),
              ],
              responses: {'200': _ok200},
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        final src = _source(doc, 'services/item_api.dart');
        expect(src, contains('queryParameters'));
        expect(src, contains("'filter'"));
      },
    );
  });

  // -------------------------------------------------------------------------
  // header parameters and merge
  // -------------------------------------------------------------------------
  group('ServiceGenerator — header parameters and merge', () {
    test(
      'header param x-request-id → method has String? xRequestId parameter',
      () {
        final doc = _makeDoc(
          operations: [
            const OperationItem(
              path: '/items',
              method: 'get',
              operationId: 'listItems',
              tags: ['item'],
              parameters: [
                ParameterObject(
                  name: 'x-request-id',
                  location: 'header',
                  required: false,
                  schema: _strSchema,
                ),
              ],
              responses: {'200': _ok200},
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        final src = _source(doc, 'services/item_api.dart');
        expect(src, contains('String? xRequestId'));
      },
    );

    test(
      'header param present → source contains {...specHeaders, ...?headers} merge pattern',
      () {
        final doc = _makeDoc(
          operations: [
            const OperationItem(
              path: '/items',
              method: 'get',
              operationId: 'listItems',
              tags: ['item'],
              parameters: [
                ParameterObject(
                  name: 'x-api-key',
                  location: 'header',
                  required: true,
                  schema: _strSchema,
                ),
              ],
              responses: {'200': _ok200},
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        final src = _source(doc, 'services/item_api.dart');
        expect(src, contains('specHeaders.addAll(headers)'));
      },
    );

    test(
      'no header params → source contains headers: headers (plain passthrough)',
      () {
        final doc = _makeDoc(
          operations: [
            const OperationItem(
              path: '/items',
              method: 'get',
              operationId: 'listItems',
              tags: ['item'],
              parameters: [],
              responses: {'200': _ok200},
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        final src = _source(doc, 'services/item_api.dart');
        expect(src, contains('headers: headers'));
        expect(src, isNot(contains('specHeaders')));
      },
    );
  });

  // -------------------------------------------------------------------------
  // request body
  // -------------------------------------------------------------------------
  group('ServiceGenerator — request body', () {
    test(
      'required request body with named schema → positional body parameter and data: body.toJson()',
      () {
        const userSchema = ObjectSchema(
          name: 'User',
          properties: [],
          required: [],
        );
        final doc = _makeDocWithSchemas(
          schemas: {'User': userSchema},
          operations: [
            const OperationItem(
              path: '/users',
              method: 'post',
              operationId: 'createUser',
              tags: ['user'],
              parameters: [],
              requestBody: RequestBodyObject(
                required: true,
                schema: ObjectSchema(
                  name: 'User',
                  properties: [],
                  required: [],
                ),
              ),
              responses: {'200': _ok200},
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        final src = _source(doc, 'services/user_api.dart');
        expect(src, contains('User body'));
        expect(src, contains('data: body.toJson()'));
      },
    );

    test(
      'optional request body (required: false) → named optional body? parameter',
      () {
        const userSchema = ObjectSchema(
          name: 'User',
          properties: [],
          required: [],
        );
        final doc = _makeDocWithSchemas(
          schemas: {'User': userSchema},
          operations: [
            const OperationItem(
              path: '/users',
              method: 'post',
              operationId: 'createUser',
              tags: ['user'],
              parameters: [],
              requestBody: RequestBodyObject(
                required: false,
                schema: ObjectSchema(
                  name: 'User',
                  properties: [],
                  required: [],
                ),
              ),
              responses: {'200': _ok200},
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        final src = _source(doc, 'services/user_api.dart');
        expect(src, contains('User? body'));
      },
    );
  });

  // -------------------------------------------------------------------------
  // 204 / void response
  // -------------------------------------------------------------------------
  group('ServiceGenerator — 204/void response', () {
    test('responses with 204 and null schema → return type Future<void>', () {
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/items/{id}',
            method: 'delete',
            operationId: 'deleteItem',
            tags: ['item'],
            parameters: [
              ParameterObject(
                name: 'id',
                location: 'path',
                required: true,
                schema: _strSchema,
              ),
            ],
            responses: {'204': ResponseObject(statusCode: '204', schema: null)},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      final src = _source(doc, 'services/item_api.dart');
      expect(src, contains('Future<void>'));
    });

    test('Future<void> method does NOT contain .data!', () {
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/items/{id}',
            method: 'delete',
            operationId: 'deleteItem',
            tags: ['item'],
            parameters: [
              ParameterObject(
                name: 'id',
                location: 'path',
                required: true,
                schema: _strSchema,
              ),
            ],
            responses: {'204': ResponseObject(statusCode: '204', schema: null)},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      final src = _source(doc, 'services/item_api.dart');
      expect(src, isNot(contains('.data!')));
    });
  });

  // -------------------------------------------------------------------------
  // array response
  // -------------------------------------------------------------------------
  group('ServiceGenerator — array response', () {
    test(
      'response with ArraySchema of named model → return type Future<List<Model>>',
      () {
        const userSchema = ObjectSchema(
          name: 'User',
          properties: [],
          required: [],
        );
        final doc = _makeDocWithSchemas(
          schemas: {'User': userSchema},
          operations: [
            const OperationItem(
              path: '/users',
              method: 'get',
              operationId: 'listUsers',
              tags: ['user'],
              parameters: [],
              responses: {
                '200': ResponseObject(
                  statusCode: '200',
                  schema: ArraySchema(
                    items: ObjectSchema(
                      name: 'User',
                      properties: [],
                      required: [],
                    ),
                  ),
                ),
              },
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        final src = _source(doc, 'services/user_api.dart');
        expect(src, contains('Future<List<User>>'));
      },
    );

    test(
      'array response → source contains .map((e) => Model.fromJson(e as Map<String, dynamic>)).toList()',
      () {
        const userSchema = ObjectSchema(
          name: 'User',
          properties: [],
          required: [],
        );
        final doc = _makeDocWithSchemas(
          schemas: {'User': userSchema},
          operations: [
            const OperationItem(
              path: '/users',
              method: 'get',
              operationId: 'listUsers',
              tags: ['user'],
              parameters: [],
              responses: {
                '200': ResponseObject(
                  statusCode: '200',
                  schema: ArraySchema(
                    items: ObjectSchema(
                      name: 'User',
                      properties: [],
                      required: [],
                    ),
                  ),
                ),
              },
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        final src = _source(doc, 'services/user_api.dart');
        expect(
          src,
          contains(
            '.map((e) => User.fromJson((e as Map<String, dynamic>))).toList()',
          ),
        );
      },
    );
  });

  // -------------------------------------------------------------------------
  // Dio override params
  // -------------------------------------------------------------------------
  group('ServiceGenerator — Dio override params on every method', () {
    // Use a POST operation so all progress callbacks are included (Dio 5.x:
    // head/delete have no progress callbacks; get has only onReceiveProgress).
    late String src;

    setUp(() {
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/items',
            method: 'post',
            operationId: 'createItem',
            tags: ['item'],
            parameters: [],
            responses: {'200': _ok200},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      src = _source(doc, 'services/item_api.dart');
    });

    test('every method contains CancelToken? cancelToken', () {
      expect(src, contains('CancelToken? cancelToken'));
    });

    test('every method contains Map<String, dynamic>? headers', () {
      expect(src, contains('Map<String, dynamic>? headers'));
    });

    test('every method contains Map<String, dynamic>? extra', () {
      expect(src, contains('Map<String, dynamic>? extra'));
    });

    test('every method contains ValidateStatus? validateStatus', () {
      expect(src, contains('ValidateStatus? validateStatus'));
    });

    test('every method contains ProgressCallback? onSendProgress', () {
      expect(src, contains('ProgressCallback? onSendProgress'));
    });

    test('every method contains ProgressCallback? onReceiveProgress', () {
      expect(src, contains('ProgressCallback? onReceiveProgress'));
    });
  });

  // -------------------------------------------------------------------------
  // Progress callback restrictions for head/delete (Dio 5.x compat)
  // -------------------------------------------------------------------------
  group('Progress callbacks omitted for head/delete', () {
    OperationItem makeSimpleOp(String method) => OperationItem(
      path: '/resource',
      method: method,
      operationId: '${method}Resource',
      tags: ['resource'],
      parameters: const [],
      responses: const {'200': _ok200},
      security: const [],
      additionalMethods: const [],
    );

    test(
      'head method does NOT include onSendProgress or onReceiveProgress',
      () {
        final doc = _makeDoc(operations: [makeSimpleOp('head')]);
        final src = _source(doc, 'services/resource_api.dart');
        expect(src, isNot(contains('ProgressCallback? onSendProgress')));
        expect(src, isNot(contains('ProgressCallback? onReceiveProgress')));
      },
    );

    test(
      'delete method does NOT include onSendProgress or onReceiveProgress',
      () {
        final doc = _makeDoc(operations: [makeSimpleOp('delete')]);
        final src = _source(doc, 'services/resource_api.dart');
        expect(src, isNot(contains('ProgressCallback? onSendProgress')));
        expect(src, isNot(contains('ProgressCallback? onReceiveProgress')));
      },
    );

    test(
      'get method does NOT include onSendProgress but includes onReceiveProgress',
      () {
        final doc = _makeDoc(operations: [makeSimpleOp('get')]);
        final src = _source(doc, 'services/resource_api.dart');
        expect(src, isNot(contains('ProgressCallback? onSendProgress')));
        expect(src, contains('ProgressCallback? onReceiveProgress'));
      },
    );
  });

  // -------------------------------------------------------------------------
  // dartdoc
  // -------------------------------------------------------------------------
  group('ServiceGenerator — dartdoc', () {
    test(
      'operation with summary "Get a user" → source contains /// Get a user',
      () {
        final doc = _makeDoc(
          operations: [
            const OperationItem(
              path: '/users/{id}',
              method: 'get',
              operationId: 'getUser',
              summary: 'Get a user',
              tags: ['user'],
              parameters: [
                ParameterObject(
                  name: 'id',
                  location: 'path',
                  required: true,
                  schema: _strSchema,
                ),
              ],
              responses: {'200': _ok200},
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        final src = _source(doc, 'services/user_api.dart');
        expect(src, contains('/// Get a user'));
      },
    );

    test(
      'parameter with description "User ID" → source contains /// - [id] User ID',
      () {
        final doc = _makeDoc(
          operations: [
            const OperationItem(
              path: '/users/{id}',
              method: 'get',
              operationId: 'getUser',
              tags: ['user'],
              parameters: [
                ParameterObject(
                  name: 'id',
                  location: 'path',
                  description: 'User ID',
                  required: true,
                  schema: _strSchema,
                ),
              ],
              responses: {'200': _ok200},
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        final src = _source(doc, 'services/user_api.dart');
        expect(src, contains('/// - [id] User ID'));
      },
    );

    test('multi-line parameter description → every line is a doc line', () {
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/reports',
            method: 'get',
            operationId: 'listReports',
            tags: ['report'],
            parameters: [
              ParameterObject(
                name: 'from',
                location: 'query',
                description:
                    'Start of the reporting window (inclusive).\n\n'
                    'Dates are interpreted in the server time zone.',
                required: false,
                schema: _strSchema,
              ),
            ],
            responses: {'200': _ok200},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      final src = _source(doc, 'services/report_api.dart');
      expect(
        src,
        contains(
          '  /// - [from] Start of the reporting window (inclusive).\n'
          '  ///\n'
          '  /// Dates are interpreted in the server time zone.\n',
        ),
      );
    });

    test(
      'multi-line summary and CRLF description → every line is a doc line',
      () {
        final doc = _makeDoc(
          operations: [
            const OperationItem(
              path: '/reports',
              method: 'get',
              operationId: 'listReports',
              summary: 'List reports\nacross all teams',
              description: 'First paragraph.\r\n\r\nSecond paragraph.',
              tags: ['report'],
              parameters: [],
              responses: {'200': _ok200},
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        final src = _source(doc, 'services/report_api.dart');
        expect(
          src,
          contains(
            '  /// List reports\n'
            '  /// across all teams\n'
            '  ///\n'
            '  /// First paragraph.\n'
            '  ///\n'
            '  /// Second paragraph.\n',
          ),
        );
      },
    );

    test('source contains /// Throws [DioException] on non-2xx response', () {
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/users',
            method: 'get',
            operationId: 'listUsers',
            tags: ['user'],
            parameters: [],
            responses: {'200': _ok200},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      final src = _source(doc, 'services/user_api.dart');
      expect(
        src,
        contains('/// Throws [dio_.DioException] on non-2xx response'),
      );
    });
  });

  // -------------------------------------------------------------------------
  // non-2xx error comment
  // -------------------------------------------------------------------------
  group('ServiceGenerator — non-2xx error comment', () {
    test(
      'operation with 400 response → source contains NOTE comment listing non-2xx codes',
      () {
        final doc = _makeDoc(
          operations: [
            const OperationItem(
              path: '/users',
              method: 'post',
              operationId: 'createUser',
              tags: ['user'],
              parameters: [],
              responses: {
                '200': _ok200,
                '400': ResponseObject(statusCode: '400'),
              },
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        final src = _source(doc, 'services/user_api.dart');
        expect(src, contains('// NOTE: only 2xx responses are handled'));
        expect(src, contains('400'));
        expect(src, isNot(contains('// TODO:')));
      },
    );

    test(
      'operation with only 2xx responses → source does NOT contain error comment',
      () {
        final doc = _makeDoc(
          operations: [
            const OperationItem(
              path: '/users',
              method: 'get',
              operationId: 'listUsers',
              tags: ['user'],
              parameters: [],
              responses: {'200': _ok200},
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        final src = _source(doc, 'services/user_api.dart');
        expect(src, isNot(contains('// NOTE: only 2xx responses are handled')));
      },
    );
  });

  // -------------------------------------------------------------------------
  // Multiple tags — use tags[0] only
  // -------------------------------------------------------------------------
  group('ServiceGenerator — multiple tags use tags[0] only', () {
    test('op with tags [users, admin] → appears in services/user_api.dart', () {
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/users',
            method: 'get',
            operationId: 'listUsers',
            tags: ['users', 'admin'],
            parameters: [],
            responses: {'200': _ok200},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      final result = _makeGen(doc).generate(doc);
      expect(
        result.containsKey('services/users_api.dart'),
        isTrue,
        reason: 'Should use first tag "users" for file name',
      );
    });

    test('op with tags [users, admin] → NOT in services/admin_api.dart', () {
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/users',
            method: 'get',
            operationId: 'listUsers',
            tags: ['users', 'admin'],
            parameters: [],
            responses: {'200': _ok200},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      final result = _makeGen(doc).generate(doc);
      expect(result.containsKey('services/admin_api.dart'), isFalse);
    });
  });

  // -------------------------------------------------------------------------
  // Warning callbacks
  // -------------------------------------------------------------------------
  group('ServiceGenerator — warning callbacks', () {
    test(
      'op with no 2xx responses → onWarning called with operation identifier',
      () {
        final warnings = <String>[];
        final doc = _makeDoc(
          operations: [
            const OperationItem(
              path: '/things',
              method: 'get',
              operationId: 'listThings',
              tags: ['thing'],
              parameters: [],
              responses: {'400': ResponseObject(statusCode: '400')},
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        _source(doc, 'services/thing_api.dart', warnings: warnings);
        expect(warnings, isNotEmpty);
        expect(warnings.any((w) => w.contains('listThings')), isTrue);
      },
    );

    test(
      'ops with only a 201 response → one aggregated warning, not one per op',
      () {
        final warnings = <String>[];
        const created = ResponseObject(
          statusCode: '201',
          schema: PrimitiveSchema(primitiveType: 'string'),
        );
        final doc = _makeDoc(
          operations: [
            const OperationItem(
              path: '/things',
              method: 'post',
              operationId: 'createThing',
              tags: ['thing'],
              parameters: [],
              responses: {'201': created},
              security: [],
              additionalMethods: [],
            ),
            const OperationItem(
              path: '/widgets',
              method: 'post',
              operationId: 'createWidget',
              tags: ['widget'],
              parameters: [],
              responses: {'201': created},
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        _source(doc, 'services/thing_api.dart', warnings: warnings);
        final non200 = warnings.where((w) => w.contains('non-200')).toList();
        expect(non200, hasLength(1));
        expect(non200.single, contains('2 operation(s)'));
        expect(non200.single, contains('createThing (201)'));
        expect(non200.single, contains('createWidget (201)'));
      },
    );

    test('op whose primary response is 200 → no non-200 warning', () {
      final warnings = <String>[];
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/things',
            method: 'get',
            operationId: 'listThings',
            tags: ['thing'],
            parameters: [],
            responses: {'200': _ok200},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      _source(doc, 'services/thing_api.dart', warnings: warnings);
      expect(warnings.where((w) => w.contains('non-200')), isEmpty);
    });
  });

  // -------------------------------------------------------------------------
  // Cookie params skipped
  // -------------------------------------------------------------------------
  group('ServiceGenerator — cookie params skipped', () {
    test(
      'op with cookie param session → method signature does NOT contain session parameter',
      () {
        final doc = _makeDoc(
          operations: [
            const OperationItem(
              path: '/secure',
              method: 'get',
              operationId: 'getSecure',
              tags: ['secure'],
              parameters: [
                ParameterObject(
                  name: 'session',
                  location: 'cookie',
                  required: false,
                  schema: _strSchema,
                ),
              ],
              responses: {'200': _ok200},
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        final src = _source(doc, 'services/secure_api.dart');
        // session should not appear as a parameter (only as part of class/doc text potentially)
        // Check the method signature area doesn't have 'String? session'
        expect(src, isNot(contains('String? session')));
      },
    );

    test('op with cookie param → onWarning called', () {
      final warnings = <String>[];
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/secure',
            method: 'get',
            operationId: 'getSecure',
            tags: ['secure'],
            parameters: [
              ParameterObject(
                name: 'session',
                location: 'cookie',
                required: false,
                schema: _strSchema,
              ),
            ],
            responses: {'200': _ok200},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      _source(doc, 'services/secure_api.dart', warnings: warnings);
      expect(warnings, isNotEmpty);
      expect(warnings.any((w) => w.contains('cookie')), isTrue);
    });
  });

  // -------------------------------------------------------------------------
  // additionalMethod warnings (OpenAPI 3.2 non-standard verbs)
  // -------------------------------------------------------------------------
  group('ServiceGenerator — additionalMethod warnings', () {
    test(
      'op with additionalMethods: [QUERY] → onWarning called containing QUERY',
      () {
        final warnings = <String>[];
        final doc = _makeDoc(
          operations: [
            const OperationItem(
              path: '/items',
              method: 'get',
              operationId: 'listItems',
              tags: ['item'],
              parameters: [],
              responses: {'200': _ok200},
              security: [],
              additionalMethods: ['QUERY'],
            ),
          ],
        );
        _source(doc, 'services/item_api.dart', warnings: warnings);
        expect(warnings, isNotEmpty);
        expect(warnings.any((w) => w.contains('QUERY')), isTrue);
      },
    );
  });

  // -------------------------------------------------------------------------
  // Inline anonymous response schema (Pitfall 6 / _schemaToType fallback)
  // -------------------------------------------------------------------------
  group('ServiceGenerator — nullable response body', () {
    const user = ObjectSchema(name: 'User', properties: [], required: []);

    String sourceFor(SchemaObject response) => _source(
      _makeDocWithSchemas(
        schemas: {'User': user},
        operations: [
          OperationItem(
            path: '/user',
            method: 'get',
            operationId: 'getUser',
            tags: const ['user'],
            parameters: const [],
            responses: {
              '200': ResponseObject(statusCode: '200', schema: response),
            },
            security: const [],
            additionalMethods: const [],
          ),
        ],
      ),
      'services/user_api.dart',
    );

    test(
      'URI bodies and list items use the strong decoder after null checks',
      () {
        const uri = PrimitiveSchema(
          primitiveType: 'string',
          format: 'uri',
          isNullable: true,
        );
        final body = sourceFor(uri);
        expect(body, contains('Future<Uri?>'));
        expect(body, contains('return null;'));
        expect(body, contains('Uri.parse(data as String)'));
        final list = sourceFor(const ArraySchema(items: uri));
        expect(list, contains('e == null ? null : Uri.parse(e as String)'));
      },
    );

    test(
      'null-only list items and nullable scalar aliases keep their type',
      () {
        final nulls = sourceFor(const ArraySchema(items: NullSchema()));
        expect(nulls, contains('Future<List<Null>>'));
        expect(nulls, contains('e as Null'));
        final labels = sourceFor(
          const ArraySchema(
            items: AllOfSchema(
              name: 'Alias',
              schemas: [
                PrimitiveSchema(
                  name: 'Label',
                  primitiveType: 'string',
                  isNullable: true,
                ),
              ],
            ),
          ),
        );
        expect(labels, contains('Future<List<String?>>'));
        expect(labels, contains('e == null ? null : e as String'));
      },
    );

    test('a nullable named body is Future<X?> and returns null', () {
      // What the parser makes of anyOf: [{$ref: User}, {type: 'null'}].
      final src = sourceFor(
        const AllOfSchema(name: 'User', schemas: [user], isNullable: true),
      );
      expect(src, contains('Future<User?> getUser('));
      expect(src, contains('if (data == null) {\n      return null;\n    }'));
      expect(src, isNot(contains('Expected JSON response body')));
    });

    test('a nullable inline body is Future<XResponse?> and returns null', () {
      final src = sourceFor(
        const ObjectSchema(
          properties: [
            SchemaProperty(
              specName: 'text',
              schema: PrimitiveSchema(primitiveType: 'string'),
              isRequired: true,
            ),
          ],
          required: ['text'],
          isNullable: true,
        ),
      );
      expect(src, contains('Future<GetUserResponse?> getUser('));
      expect(src, contains('return null;'));
    });

    test('a nullable list body is Future<List<X>?> and returns null', () {
      final src = sourceFor(const ArraySchema(items: user, isNullable: true));
      expect(src, contains('Future<List<User>?> getUser('));
      expect(src, contains('return null;'));
    });

    test('nullable items are List<X?> and decode null as null', () {
      final src = sourceFor(
        const ArraySchema(
          items: AllOfSchema(name: 'User', schemas: [user], isNullable: true),
        ),
      );
      expect(src, contains('Future<List<User?>> getUser('));
      expect(
        src,
        contains(
          'e == null ? null : User.fromJson((e as Map<String, dynamic>))',
        ),
      );
      // The list itself is not nullable.
      expect(src, contains('Expected JSON list response body'));
    });

    test('a nullable inline primitive body is Future<T?>', () {
      final src = sourceFor(
        const PrimitiveSchema(primitiveType: 'string', isNullable: true),
      );
      expect(src, contains('Future<String?> getUser('));
      expect(src, contains('_dio.get<dynamic>('));
      expect(src, contains('return null;'));
      expect(src, contains('return data as String;'));
    });

    test('a num typedef body is decoded as num, not with fromJson', () {
      const score = PrimitiveSchema(
        name: 'Score',
        primitiveType: numericPrimitiveType,
      );
      final src = sourceFor(score);
      expect(src, contains('Future<num> getUser('));
      expect(src, contains('return data as num;'));
      expect(src, isNot(contains('Score.fromJson')));
    });

    test('a list of nullable primitives is List<T?>', () {
      final src = sourceFor(
        const ArraySchema(
          items: PrimitiveSchema(primitiveType: 'string', isNullable: true),
        ),
      );
      expect(src, contains('Future<List<String?>> getUser('));
      expect(src, contains('e == null ? null : e as String'));
      expect(src, isNot(contains('.fromJson(')));
    });

    test('a list of inline objects is a list of JSON maps', () {
      final src = sourceFor(
        const ArraySchema(items: ObjectSchema(properties: [], required: [])),
      );
      expect(src, contains('Future<List<Map<String, dynamic>>> getUser('));
      expect(src, contains('Map<String, dynamic>.from((e as Map))'));
      expect(src, isNot(contains('Map<String, dynamic>.fromJson')));
    });

    test('list and item nullability follow intermediate aliases', () {
      for (final nullable in [true, false]) {
        final q = nullable ? '?' : '';
        final src = sourceFor(_wrappedList(nullable));
        expect(src, contains('Future<List<String$q>$q>'));
      }
    });

    test('a non-nullable body still throws on null', () {
      final src = sourceFor(user);
      expect(src, contains('Future<User> getUser('));
      expect(src, contains('Expected JSON response body but received null.'));
    });
  });

  group('ServiceGenerator — scalar request body', () {
    String postSource(SchemaObject body, {bool required = true}) => _source(
      _makeDocWithSchemas(
        schemas: {if (body.name != null) body.name!: body},
        operations: [
          OperationItem(
            path: '/score',
            method: 'post',
            operationId: 'postScore',
            tags: const ['score'],
            parameters: const [],
            requestBody: RequestBodyObject(
              required: required,
              schema: body,
              mediaType: 'application/json',
            ),
            responses: const {'204': ResponseObject(statusCode: '204')},
            security: const [],
            additionalMethods: const [],
          ),
        ],
      ),
      'services/score_api.dart',
    );

    // Dio only sends a Map, a List<Map> or a String as JSON: anything else
    // goes out through toString(), and a String unquoted. So a scalar body is
    // JSON-encoded by the generated code.
    test('a num typedef body is JSON-encoded, without toJson', () {
      final src = postSource(
        const PrimitiveSchema(
          name: 'Score',
          primitiveType: numericPrimitiveType,
        ),
      );
      expect(src, contains('num body'));
      expect(src, contains('data: jsonEncode(body),'));
      expect(src, contains("import 'dart:convert';"));
      expect(src, isNot(contains('toJson')));
      expect(src, isNot(contains('score.dart')));
    });

    test('a string body is JSON-encoded, so it is sent quoted', () {
      final src = postSource(const PrimitiveSchema(primitiveType: 'string'));
      expect(src, contains('String body'));
      expect(src, contains('data: jsonEncode(body),'));
    });

    test('an optional date-time body is sent as ISO-8601 when given', () {
      final src = postSource(
        const PrimitiveSchema(primitiveType: 'string', format: 'date-time'),
        required: false,
      );
      expect(src, contains('DateTime? body'));
      expect(
        src,
        contains(
          'data: body == null ? null : jsonEncode(body.toIso8601String()),',
        ),
      );
    });

    test('a required nullable body takes null and sends a JSON null', () {
      final src = postSource(
        const PrimitiveSchema(primitiveType: 'integer', isNullable: true),
      );
      expect(src, contains('int? body'));
      expect(src, contains('data: jsonEncode(body),'));
    });

    test('a list of nullable scalars is typed with its items', () {
      final src = postSource(
        const ArraySchema(
          items: PrimitiveSchema(primitiveType: 'string', isNullable: true),
        ),
      );
      expect(src, contains('List<String?> body'));
      expect(src, contains('data: jsonEncode(body),'));
    });

    test('list and item nullability follow intermediate aliases', () {
      for (final nullable in [true, false]) {
        final q = nullable ? '?' : '';
        final src = postSource(_wrappedList(nullable));
        expect(src, contains('List<String$q>$q body'));
      }
    });

    test('chained URI aliases in requests use nullable wire strings', () {
      final src = postSource(
        const ArraySchema(
          items: AllOfSchema(
            name: 'Alias',
            schemas: [
              AllOfSchema(
                schemas: [
                  PrimitiveSchema(
                    name: 'Link',
                    primitiveType: 'string',
                    format: 'uri',
                    isNullable: true,
                  ),
                ],
              ),
            ],
          ),
        ),
      );
      expect(src, contains('List<Uri?> body'));
      expect(src, contains('e == null ? null : e.toString()'));
    });

    test('a list of date-times is sent as their wire values', () {
      final src = postSource(
        const ArraySchema(
          items: PrimitiveSchema(
            primitiveType: 'string',
            format: 'date-time',
            isNullable: true,
          ),
        ),
      );
      expect(src, contains('List<DateTime?> body'));
      expect(
        src,
        contains('jsonEncode(body.map((e) => e?.toIso8601String()).toList())'),
      );
    });
  });

  group('ServiceGenerator — inline anonymous response schema fallback', () {
    test(
      'inline response schema registered in registry → emitted return type is computed class name',
      () {
        // The NameRegistry registers inline response schemas using the operation base name.
        // For operationId 'getWidget', the registry key is 'GetWidgetResponse'.
        // We need to provide the schema as a ResponseObject with a non-null schema
        // that has name == null (inline/anonymous). The registry will pick up
        // 'GetWidgetResponse' from pass-1 collection.
        final inlineSchema = const ObjectSchema(
          // name is null — anonymous inline schema
          properties: [],
          required: [],
        );

        final doc = _makeDocWithSchemas(
          schemas: const {},
          operations: [
            OperationItem(
              path: '/widgets',
              method: 'get',
              operationId: 'getWidget',
              tags: ['widget'],
              parameters: const [],
              responses: {
                '200': ResponseObject(statusCode: '200', schema: inlineSchema),
              },
              security: const [],
              additionalMethods: const [],
            ),
          ],
        );
        final src = _source(doc, 'services/widget_api.dart');
        // NameRegistry registers 'GetWidgetResponse' from the inline schema collection pass.
        // ServiceGenerator should resolve it to 'GetWidgetResponse' class name.
        expect(src, contains('GetWidgetResponse'));
        // Return type should be Future<GetWidgetResponse>, not Future<Map<String, dynamic>>
        expect(src, contains('Future<GetWidgetResponse>'));
        expect(src, isNot(contains('Future<Map<String, dynamic>>')));
      },
    );

    test(
      'genuinely anonymous response schema not in registry → emitted return type is Map<String, dynamic>',
      () {
        // Build a doc where the response schema has name=null but there is NO
        // matching operationId-based registry entry (simulate by using a doc with
        // schemas only and a manually-constructed operation not registered in the registry).
        // The simplest approach: create a SpecDocument that has a response schema
        // but build a registry from a DIFFERENT doc that has no operations (no inline schemas).
        // Then call ServiceGenerator directly with the mis-matched registry.
        final emptyDoc = _makeDoc(); // registry built from empty doc
        final registry = buildNameRegistry(emptyDoc);

        final inlineSchema = const ObjectSchema(properties: [], required: []);

        final operationDoc = _makeDoc(
          operations: [
            OperationItem(
              path: '/unknown',
              method: 'get',
              operationId: 'unknownOp',
              tags: ['unknown'],
              parameters: const [],
              responses: {
                '200': ResponseObject(statusCode: '200', schema: inlineSchema),
              },
              security: const [],
              additionalMethods: const [],
            ),
          ],
        );

        // Build the generator using the empty registry (no inline schemas registered)
        final gen = ServiceGenerator(
          registry,
          ModelLayout.build(operationDoc, registry),
        );
        final result = gen.generate(operationDoc);
        final src =
            result['services/unknown_api.dart'] ??
            (throw StateError('File not found'));

        expect(src, contains('Map<String, dynamic>'));
      },
    );
  });

  // -------------------------------------------------------------------------
  // Alphabetical ordering (D2)
  // -------------------------------------------------------------------------
  group('ServiceGenerator — alphabetical ordering (D2)', () {
    test(
      'two ops in same tag: second name alphabetically first → methods appear in alphabetical order',
      () {
        // operationId 'zMethod' → method name 'zmethod' (toPascalCase normalizes to 'Zmethod')
        // operationId 'aMethod' → method name 'amethod' (toPascalCase normalizes to 'Amethod')
        // 'amethod' < 'zmethod' alphabetically, so 'amethod' should appear first.
        final doc = _makeDoc(
          operations: [
            const OperationItem(
              path: '/resources',
              method: 'post',
              operationId: 'zMethod',
              tags: ['api'],
              parameters: [],
              responses: {'200': _ok200},
              security: [],
              additionalMethods: [],
            ),
            const OperationItem(
              path: '/resources',
              method: 'get',
              operationId: 'aMethod',
              tags: ['api'],
              parameters: [],
              responses: {'200': _ok200},
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        final src = _source(doc, 'services/api_api.dart');
        // toPascalCase normalizes identifiers: 'aMethod'→'Amethod', 'zMethod'→'Zmethod'
        // → Dart method names: 'amethod' and 'zmethod'
        final aIdx = src.indexOf('amethod(');
        final zIdx = src.indexOf('zmethod(');
        expect(aIdx, isNot(-1), reason: 'amethod should be present');
        expect(zIdx, isNot(-1), reason: 'zmethod should be present');
        expect(
          aIdx,
          lessThan(zIdx),
          reason: 'amethod must appear before zmethod (alphabetical order)',
        );
      },
    );

    test(
      'imports appear in sorted order — model imports are sorted alphabetically',
      () {
        // Two operations in same tag with different named model responses
        const alphaSchema = ObjectSchema(
          name: 'Alpha',
          properties: [],
          required: [],
        );
        const zetaSchema = ObjectSchema(
          name: 'Zeta',
          properties: [],
          required: [],
        );
        final doc = _makeDocWithSchemas(
          schemas: {'Alpha': alphaSchema, 'Zeta': zetaSchema},
          operations: [
            const OperationItem(
              path: '/zeta',
              method: 'get',
              operationId: 'getZeta',
              tags: ['mixed'],
              parameters: [],
              responses: {
                '200': ResponseObject(
                  statusCode: '200',
                  schema: ObjectSchema(
                    name: 'Zeta',
                    properties: [],
                    required: [],
                  ),
                ),
              },
              security: [],
              additionalMethods: [],
            ),
            const OperationItem(
              path: '/alpha',
              method: 'get',
              operationId: 'getAlpha',
              tags: ['mixed'],
              parameters: [],
              responses: {
                '200': ResponseObject(
                  statusCode: '200',
                  schema: ObjectSchema(
                    name: 'Alpha',
                    properties: [],
                    required: [],
                  ),
                ),
              },
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        final src = _source(doc, 'services/mixed_api.dart');
        // alpha.dart import should appear before zeta.dart import
        final alphaImportIdx = src.indexOf("import '../models/alpha.dart'");
        final zetaImportIdx = src.indexOf("import '../models/zeta.dart'");
        expect(
          alphaImportIdx,
          isNot(-1),
          reason: 'alpha.dart import should be present',
        );
        expect(
          zetaImportIdx,
          isNot(-1),
          reason: 'zeta.dart import should be present',
        );
        expect(
          alphaImportIdx,
          lessThan(zetaImportIdx),
          reason: 'alpha.dart import must appear before zeta.dart import',
        );
      },
    );
  });

  // -------------------------------------------------------------------------
  // Empty response schema → Future<void>
  // -------------------------------------------------------------------------
  group('ServiceGenerator — empty response schema {} → Future<void>', () {
    test(
      'operation with 201 response schema null (parsed from empty {}) → return type Future<void>',
      () {
        // When the spec has "schema: {}" the parser now sets schema = null.
        // The service generator must then emit Future<void>, not RegisterDeviceResponse.
        final doc = _makeDoc(
          operations: [
            const OperationItem(
              path: '/devices',
              method: 'post',
              operationId: 'registerDevice',
              tags: ['devices'],
              parameters: [],
              responses: {
                '201': ResponseObject(statusCode: '201', schema: null),
              },
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        final src = _source(doc, 'services/devices_api.dart');
        expect(src, contains('Future<void>'));
        expect(src, isNot(contains('RegisterDeviceResponse')));
      },
    );
  });

  // -------------------------------------------------------------------------
  // date-time parameters
  // -------------------------------------------------------------------------
  group('ServiceGenerator — date-time parameters', () {
    const dateTimeSchema = PrimitiveSchema(
      primitiveType: 'string',
      format: 'date-time',
    );

    test('path param with format: date-time → typed DateTime', () {
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/events/{at}',
            method: 'get',
            operationId: 'getEvent',
            tags: ['event'],
            parameters: [
              ParameterObject(
                name: 'at',
                location: 'path',
                required: true,
                schema: dateTimeSchema,
              ),
            ],
            responses: {'200': _ok200},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      final src = _source(doc, 'services/event_api.dart');
      expect(src, contains('DateTime at'));
    });

    test(
      'date-time path param → interpolation uses toIso8601String(), not a bare '
      'identifier nor toString()',
      () {
        final doc = _makeDoc(
          operations: [
            const OperationItem(
              path: '/events/{at}',
              method: 'get',
              operationId: 'getEvent',
              tags: ['event'],
              parameters: [
                ParameterObject(
                  name: 'at',
                  location: 'path',
                  required: true,
                  schema: dateTimeSchema,
                ),
              ],
              responses: {'200': _ok200},
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        final src = _source(doc, 'services/event_api.dart');
        expect(src, contains(r'${Uri.encodeComponent(at.toIso8601String())}'));
        expect(src, isNot(contains(r'${Uri.encodeComponent(at)}')));
        expect(src, isNot(contains('at.toString()')));
      },
    );

    test('plain string path param still interpolated without conversion', () {
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/users/{id}',
            method: 'get',
            operationId: 'getUser',
            tags: ['user'],
            parameters: [
              ParameterObject(
                name: 'id',
                location: 'path',
                required: true,
                schema: _strSchema,
              ),
            ],
            responses: {'200': _ok200},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      final src = _source(doc, 'services/user_api.dart');
      expect(src, contains(r'${Uri.encodeComponent(id)}'));
    });

    test('date-time query param → serialized with toIso8601String()', () {
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/events',
            method: 'get',
            operationId: 'listEvents',
            tags: ['event'],
            parameters: [
              ParameterObject(
                name: 'since',
                location: 'query',
                required: true,
                schema: dateTimeSchema,
              ),
              ParameterObject(
                name: 'until',
                location: 'query',
                required: false,
                schema: dateTimeSchema,
              ),
            ],
            responses: {'200': _ok200},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      final src = _source(doc, 'services/event_api.dart');
      expect(src, contains('since.toIso8601String()'));
      expect(src, contains('until?.toIso8601String()'));
    });
  });

  // -------------------------------------------------------------------------
  // Object path parameter warning
  // -------------------------------------------------------------------------
  group('ServiceGenerator — object path parameter', () {
    test(
      'object path param is written as key,value pairs, without warning',
      () {
        final warnings = <String>[];
        final doc = _makeDocWithSchemas(
          schemas: const {
            'Filter': ObjectSchema(
              name: 'Filter',
              properties: [],
              required: [],
            ),
          },
          operations: [
            const OperationItem(
              path: '/search/{filter}',
              method: 'get',
              operationId: 'search',
              tags: ['search'],
              parameters: [
                ParameterObject(
                  name: 'filter',
                  location: 'path',
                  required: true,
                  schema: ObjectSchema(
                    name: 'Filter',
                    properties: [],
                    required: [],
                  ),
                ),
              ],
              responses: {'200': _ok200},
              security: [],
              additionalMethods: [],
            ),
          ],
        );
        final src = _source(
          doc,
          'services/search_api.dart',
          warnings: warnings,
        );
        expect(src, contains('filter.toJson().entries'));
        expect(warnings, isEmpty);
      },
    );

    test('enum path param → no object warning', () {
      final warnings = <String>[];
      final doc = _makeDocWithSchemas(
        schemas: const {
          'Status': EnumSchema(
            name: 'Status',
            enumType: 'string',
            values: ['a', 'b'],
          ),
        },
        operations: [
          const OperationItem(
            path: '/things/{status}',
            method: 'get',
            operationId: 'getByStatus',
            tags: ['thing'],
            parameters: [
              ParameterObject(
                name: 'status',
                location: 'path',
                required: true,
                schema: EnumSchema(
                  name: 'Status',
                  enumType: 'string',
                  values: ['a', 'b'],
                ),
              ),
            ],
            responses: {'200': _ok200},
            security: [],
            additionalMethods: [],
          ),
        ],
      );
      _source(doc, 'services/thing_api.dart', warnings: warnings);
      expect(
        warnings.any((w) => w.contains('Path parameter "status"')),
        isFalse,
      );
    });
  });

  // -------------------------------------------------------------------------
  // List of a polymorphic oneOf
  // -------------------------------------------------------------------------
  group('ServiceGenerator — list of a polymorphic oneOf', () {
    const payload = OneOfSchema(
      name: 'Payload',
      variants: [
        ObjectSchema(name: 'Customer', properties: [], required: []),
        PrimitiveSchema(primitiveType: 'string'),
      ],
    );

    SpecDocument buildDoc() => _makeDocWithSchemas(
      schemas: const {
        'Customer': ObjectSchema(
          name: 'Customer',
          properties: [],
          required: [],
        ),
        'Payload': payload,
      },
      operations: [
        const OperationItem(
          path: '/payloads',
          method: 'get',
          operationId: 'listPayloads',
          tags: ['payload'],
          parameters: [],
          responses: {
            '200': ResponseObject(
              statusCode: '200',
              schema: ArraySchema(items: payload),
            ),
          },
          security: [],
          additionalMethods: [],
        ),
      ],
    );

    test('array of a polymorphic union → item decode has no map cast', () {
      final src = _source(buildDoc(), 'services/payload_api.dart');
      expect(src, contains('Future<List<Payload>>'));
      expect(src, contains('Payload.fromJson(e)'));
      expect(src, isNot(contains('e as Map<String, dynamic>')));
    });

    test(
      'array of a polymorphic union → Dio call stays typed List<dynamic>',
      () {
        final src = _source(buildDoc(), 'services/payload_api.dart');
        expect(src, contains('<List<dynamic>>'));
      },
    );

    SpecDocument buildBareDoc() => _makeDocWithSchemas(
      schemas: const {
        'Customer': ObjectSchema(
          name: 'Customer',
          properties: [],
          required: [],
        ),
        'Payload': payload,
      },
      operations: [
        const OperationItem(
          path: '/payloads/{id}',
          method: 'get',
          operationId: 'getPayload',
          tags: ['payload'],
          parameters: [],
          responses: {
            '200': ResponseObject(statusCode: '200', schema: payload),
          },
          security: [],
          additionalMethods: [],
        ),
      ],
    );

    test('bare polymorphic union → Dio call is dynamic and decode has no '
        'map cast', () {
      // The union can decode a String as well as a Customer, so the response
      // body is not necessarily a JSON object.
      final src = _source(buildBareDoc(), 'services/payload_api.dart');
      expect(src, contains('_dio.get<dynamic>('));
      expect(src, contains('Payload.fromJson(data)'));
      expect(src, isNot(contains('as Map<String, dynamic>')));
    });
  });

  group('ServiceGenerator — query parameter style and explode', () {
    const intArray = ArraySchema(items: _intSchema);

    // Collapsed, so the assertions do not depend on the formatter's wrapping.
    String generate(ParameterObject parameter) => _compact(
      _source(
        _makeDoc(
          operations: [
            OperationItem(
              path: '/items',
              method: 'get',
              operationId: 'listItems',
              tags: const ['item'],
              parameters: [parameter],
              responses: const {'200': _ok200},
              security: const [],
              additionalMethods: const [],
            ),
          ],
        ),
        'services/item_api.dart',
      ),
    );

    test('array items type the parameter', () {
      final src = generate(
        const ParameterObject(
          name: 'ids',
          location: 'query',
          required: false,
          schema: intArray,
        ),
      );
      expect(src, contains(_compact('List<int>? ids')));
      expect(src, isNot(contains(_compact('List<dynamic>'))));
    });

    test('form without explode uses the csv list format', () {
      final src = generate(
        const ParameterObject(
          name: 'ids',
          location: 'query',
          required: false,
          schema: intArray,
          explode: false,
        ),
      );
      expect(
        src,
        contains(_compact('dio_.ListParam(ids,dio_.ListFormat.csv)')),
      );
    });

    test('spaceDelimited and pipeDelimited use ssv and pipes', () {
      for (final (style, format) in [
        ('spaceDelimited', 'ssv'),
        ('pipeDelimited', 'pipes'),
      ]) {
        final src = generate(
          ParameterObject(
            name: 'ids',
            location: 'query',
            required: false,
            schema: intArray,
            style: style,
          ),
        );
        expect(
          src,
          contains(_compact('dio_.ListParam(ids,dio_.ListFormat.$format)')),
        );
      }
    });

    test('a required array stays in the initial map', () {
      final src = generate(
        const ParameterObject(
          name: 'ids',
          location: 'query',
          required: true,
          schema: intArray,
          explode: false,
        ),
      );
      expect(
        src,
        contains(_compact("'ids': dio_.ListParam(ids,dio_.ListFormat.csv)")),
      );
    });
    test(
      'an exploded array is a multi ListParam, whatever the Dio default',
      () {
        final src = generate(
          const ParameterObject(
            name: 'ids',
            location: 'query',
            required: false,
            schema: intArray,
          ),
        );
        expect(
          src,
          contains(_compact('dio_.ListParam(ids,dio_.ListFormat.multi)')),
        );
      },
    );

    test('nullable array items type the list with nullable elements', () {
      final src = generate(
        const ParameterObject(
          name: 'ids',
          location: 'query',
          required: false,
          schema: ArraySchema(
            items: PrimitiveSchema(primitiveType: 'integer', isNullable: true),
          ),
        ),
      );
      expect(src, contains(_compact('List<int?>? ids')));
    });

    test('non-null array items keep a List<int>', () {
      final src = generate(
        const ParameterObject(
          name: 'ids',
          location: 'query',
          required: false,
          schema: intArray,
        ),
      );
      expect(src, contains(_compact('List<int>? ids')));
      expect(src, isNot(contains(_compact('List<int?>'))));
    });

    test('nullable date-time items convert null-safely', () {
      final src = generate(
        const ParameterObject(
          name: 'since',
          location: 'query',
          required: false,
          schema: ArraySchema(
            items: PrimitiveSchema(
              primitiveType: 'string',
              format: 'date-time',
              isNullable: true,
            ),
          ),
        ),
      );
      expect(src, contains(_compact('e?.toIso8601String()')));
    });
  });
}

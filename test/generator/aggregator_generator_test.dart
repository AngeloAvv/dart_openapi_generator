import 'package:dart_openapi_generator/src/date_time_converter.dart';
import 'package:dart_openapi_generator/src/model_class_modifier.dart';
import 'package:dart_openapi_generator/src/generator/aggregator_generator.dart';
import 'package:dart_openapi_generator/src/generator_config.dart';
import 'package:dart_openapi_generator/src/model/spec_document.dart';
import 'package:test/test.dart';

// ---------------------------------------------------------------------------
// Fixture helpers
// ---------------------------------------------------------------------------

SpecDocument _makeDoc({
  String baseUrl = 'https://api.example.com',
  List<ServerObject> servers = const [],
  List<OperationItem> operations = const [],
  Map<String, SecurityScheme> securitySchemes = const {},
}) => SpecDocument(
  specVersion: '3.0.3',
  title: 'Test',
  baseUrl: baseUrl,
  servers: servers,
  schemas: const {},
  operations: operations,
  securitySchemes: securitySchemes,
);

GeneratorConfig _makeConfig({
  String clientName = 'ApiClient',
  String outputDir = 'lib/generated',
}) => GeneratorConfig(
  inputSpec: 'openapi.yaml',
  outputDir: outputDir,
  clientName: clientName,
  dateTimeConverter: DateTimeConverter.iso8601,
  modelClassModifier: ModelClassModifier.final$,
  debugLogging: false,
);

OperationItem _op(String tag, {String path = '/test', String method = 'get'}) =>
    OperationItem(
      path: path,
      method: method,
      tags: [tag],
      parameters: const [],
      responses: const {},
      security: const [],
    );

/// Calls AggregatorGenerator.generate() and returns the api_client.dart source.
String _generate(SpecDocument doc, {String clientName = 'ApiClient'}) {
  final config = _makeConfig(clientName: clientName);
  final generator = const AggregatorGenerator();
  final result = generator.generate(doc, config);
  return result['api_client.dart'] ??
      (throw StateError('api_client.dart not found. Got: ${result.keys}'));
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  // -------------------------------------------------------------------------
  // Class name
  // -------------------------------------------------------------------------
  group('class name', () {
    test(
      'generate() output contains "class ApiClient" for default clientName',
      () {
        final source = _generate(_makeDoc());
        expect(source, contains('class ApiClient'));
      },
    );

    test(
      'generate() output contains "class PetClient" for clientName PetClient',
      () {
        final source = _generate(_makeDoc(), clientName: 'PetClient');
        expect(source, contains('class PetClient'));
      },
    );
  });

  // -------------------------------------------------------------------------
  // Service fields
  // -------------------------------------------------------------------------
  group('service fields', () {
    test(
      'operations with two distinct tags produce two late final service fields',
      () {
        final doc = _makeDoc(
          operations: [
            _op('users', path: '/users'),
            _op('products', path: '/products'),
          ],
        );
        final source = _generate(doc);
        expect(
          source,
          contains('late final UsersApi users = UsersApi(_transport)'),
        );
        expect(
          source,
          contains('late final ProductsApi products = ProductsApi(_transport)'),
        );
      },
    );

    test('service fields are emitted in alphabetical order', () {
      final doc = _makeDoc(
        operations: [
          _op('users', path: '/users'),
          _op('accounts', path: '/accounts'),
        ],
      );
      final source = _generate(doc);
      final accountsIdx = source.indexOf('late final AccountsApi');
      final usersIdx = source.indexOf('late final UsersApi');
      expect(
        accountsIdx,
        lessThan(usersIdx),
        reason: '"accounts" field should appear before "users" field',
      );
    });

    test('reserved-word tag "class" gets trailing underscore escape', () {
      final doc = _makeDoc(operations: [_op('class')]);
      final source = _generate(doc);
      // The field name for 'class' must be escaped to 'class_'
      expect(source, contains('class_'));
    });

    test('untagged operation produces "Default" tag', () {
      final doc = _makeDoc(
        operations: [
          const OperationItem(
            path: '/test',
            method: 'get',
            tags: [],
            parameters: [],
            responses: {},
            security: [],
          ),
        ],
      );
      final source = _generate(doc);
      expect(source, contains('DefaultApi'));
    });
  });

  // -------------------------------------------------------------------------
  // Constructor signature
  // -------------------------------------------------------------------------
  group('constructor signature', () {
    test('the HTTP client is reached through its transport', () {
      final source = _generate(_makeDoc());
      expect(source, contains("import 'dio_transport.dart';"));
      expect(source, isNot(contains('package:dio')));
    });

    test('constructor contains all required parameter types', () {
      final source = _generate(_makeDoc());
      expect(source, contains('ApiClient({'));
      expect(source, contains('ApiTransport? transport'));
      expect(source, contains('DioTransport.create('));
      expect(source, contains('String? baseUrl'));
      expect(source, contains('List<ApiInterceptor>? interceptors'));
      expect(source, contains('Duration connectTimeout'));
      expect(source, contains('Duration receiveTimeout'));
    });
  });

  // -------------------------------------------------------------------------
  // _defaultBaseUrl constant
  // -------------------------------------------------------------------------
  group('_defaultBaseUrl', () {
    test('non-empty baseUrl is embedded in _defaultBaseUrl constant', () {
      final source = _generate(_makeDoc(baseUrl: 'https://api.example.com'));
      expect(
        source,
        contains(
          "static const String _defaultBaseUrl = 'https://api.example.com'",
        ),
      );
    });

    test('empty baseUrl produces empty string constant', () {
      final source = _generate(_makeDoc(baseUrl: ''));
      expect(source, contains("static const String _defaultBaseUrl = ''"));
    });
  });

  // -------------------------------------------------------------------------
  // servers
  // -------------------------------------------------------------------------
  group('servers', () {
    const regional = ServerObject(
      url: 'https://{region}.example.com/{basePath}',
      description: 'Regional.',
      variables: {
        'region': ServerVariable(defaultValue: 'eu', enumValues: ['eu', 'us']),
        'basePath': ServerVariable(defaultValue: 'v1'),
      },
    );
    const sandbox = ServerObject(url: 'https://sandbox.example.com');

    test('servers lists every server with its variable defaults', () {
      final source = _generate(_makeDoc(servers: [regional, sandbox]));
      expect(
        source,
        matches(
          RegExp(
            r"static const List<String> servers = \[\s*"
            r"'https://eu\.example\.com/v1',\s*"
            r"'https://sandbox\.example\.com',?\s*\];",
          ),
        ),
      );
    });

    test('a server with variables gets a typed builder method', () {
      final source = _generate(_makeDoc(servers: [regional, sandbox]));
      expect(source, contains('static String server0({'));
      expect(source, contains('ApiClientServer0Region region ='));
      expect(source, contains('ApiClientServer0Region.eu'));
      expect(source, contains("String basePath = 'v1'"));
      expect(
        source,
        contains(r"'https://${region.value}.example.com/${basePath}'"),
      );
      expect(source, isNot(contains('server1(')));
    });

    test('an enum variable becomes an enum of its values', () {
      final source = _generate(_makeDoc(servers: [regional]));
      expect(source, contains('enum ApiClientServer0Region {'));
      expect(source, contains("eu('eu'),"));
      expect(source, contains("us('us');"));
    });

    test('values that are not identifiers get valid enum names', () {
      final source = _generate(
        _makeDoc(
          servers: [
            const ServerObject(
              url: 'https://x.example.com:{port}',
              variables: {
                'port': ServerVariable(
                  defaultValue: '443',
                  enumValues: ['443', '8443'],
                ),
              },
            ),
          ],
        ),
      );
      expect(source, contains("v443('443')"));
      expect(source, contains('ApiClientServer0Port.v443'));
    });

    test('servers without variables need no builder method', () {
      final source = _generate(_makeDoc(servers: [sandbox]));
      expect(source, isNot(contains('server0(')));
    });
  });

  // -------------------------------------------------------------------------
  // bearerAuth factory
  // -------------------------------------------------------------------------
  group('bearerAuth factory', () {
    test(
      'http/bearer scheme → source contains static ApiInterceptor bearerAuth',
      () {
        final doc = _makeDoc(
          securitySchemes: {
            'bearerAuth': const SecurityScheme(
              name: 'bearerAuth',
              type: 'http',
              scheme: 'bearer',
            ),
          },
        );
        final source = _generate(doc);
        expect(source, contains('static ApiInterceptor bearerAuth('));
        expect(source, contains("String scheme = 'bearerAuth'"));
      },
    );

    test(
      'the interceptor only adds the token when the operation requires it',
      () {
        final doc = _makeDoc(
          securitySchemes: {
            'bearerAuth': const SecurityScheme(
              name: 'bearerAuth',
              type: 'http',
              scheme: 'bearer',
            ),
          },
        );
        final source = _generate(doc);
        expect(
          source.replaceAll(RegExp(r'\s+'), ''),
          contains(
            'if(!request.requires(scheme)||'
            'request.header(\'Authorization\')!=null){returnnext(request);}'
            "returnnext(request.withHeader('Authorization','Bearer\$token'));",
          ),
        );
      },
    );

    test('no bearer scheme → no bearerAuth in source', () {
      final source = _generate(_makeDoc());
      expect(source, isNot(contains('bearerAuth')));
    });
  });

  // -------------------------------------------------------------------------
  // oauth2Auth factory
  // -------------------------------------------------------------------------
  group('oauth2Auth factory', () {
    for (final type in ['oauth2', 'openIdConnect']) {
      test(
        '$type scheme → source contains static ApiInterceptor oauth2Auth',
        () {
          final doc = _makeDoc(
            securitySchemes: {'sso': SecurityScheme(name: 'sso', type: type)},
          );
          final source = _generate(doc);
          expect(source, contains('static ApiInterceptor oauth2Auth('));
          expect(
            source.replaceAll(RegExp(r'\s+'), ''),
            contains('Future<String>Function(List<String>scopes)tokenProvider'),
          );
          expect(source, contains("String scheme = 'sso'"));
        },
      );
    }

    test(
      'the token is fetched only when the operation requires the scheme',
      () {
        final doc = _makeDoc(
          securitySchemes: {
            'sso': const SecurityScheme(name: 'sso', type: 'oauth2'),
          },
        );
        final compact = _generate(doc).replaceAll(RegExp(r'\s+'), '');
        expect(
          compact,
          contains(
            'if(!request.requires(scheme)||'
            'request.header(\'Authorization\')!=null){returnnext(request);}'
            'finaltoken=awaittokenProvider(request.scopesOf(scheme));'
            "returnnext(request.withHeader('Authorization','Bearer\$token'));",
          ),
        );
      },
    );

    test('a tag named like the helper gets another field name', () {
      final source = _generate(
        _makeDoc(
          operations: [_op('oauth2 auth')],
          securitySchemes: {
            'sso': const SecurityScheme(name: 'sso', type: 'oauth2'),
          },
        ),
      );
      expect(source, contains('static ApiInterceptor oauth2Auth('));
      expect(source, contains('late final Oauth2AuthApi oauth2Auth2'));
      expect(source, isNot(contains('late final Oauth2AuthApi oauth2Auth ')));
    });

    test('oauth2 and openIdConnect together generate a single oauth2Auth', () {
      final doc = _makeDoc(
        securitySchemes: {
          'a': const SecurityScheme(name: 'a', type: 'oauth2'),
          'b': const SecurityScheme(name: 'b', type: 'openIdConnect'),
        },
      );
      final source = _generate(doc);
      expect(
        'static ApiInterceptor oauth2Auth('.allMatches(source),
        hasLength(1),
      );
      expect(source, contains("String scheme = 'a'"));
    });

    test('no oauth2 scheme → no oauth2Auth in source', () {
      expect(_generate(_makeDoc()), isNot(contains('oauth2Auth')));
    });
  });

  // -------------------------------------------------------------------------
  // apiKeyAuth factory (header)
  // -------------------------------------------------------------------------
  group('apiKeyAuth factory', () {
    test(
      'apiKey in:header → source contains static ApiInterceptor apiKeyAuth',
      () {
        final doc = _makeDoc(
          securitySchemes: {
            'apiKeyHeader': const SecurityScheme(
              name: 'apiKeyHeader',
              type: 'apiKey',
              location: 'header',
              paramName: 'X-Api-Key',
            ),
          },
        );
        final source = _generate(doc);
        expect(source, contains('static ApiInterceptor apiKeyAuth'));
        expect(source, contains('String apiKey'));
        expect(source, contains('String headerName'));
      },
    );

    test('no apiKey header scheme → no apiKeyAuth in source', () {
      final source = _generate(_makeDoc());
      expect(source, isNot(contains('apiKeyAuth')));
    });
  });

  // -------------------------------------------------------------------------
  // apiKeyQueryAuth factory (query)
  // -------------------------------------------------------------------------
  group('apiKeyQueryAuth factory', () {
    test(
      'apiKey in:query → source contains static ApiInterceptor apiKeyQueryAuth',
      () {
        final doc = _makeDoc(
          securitySchemes: {
            'apiKeyQuery': const SecurityScheme(
              name: 'apiKeyQuery',
              type: 'apiKey',
              location: 'query',
              paramName: 'api_key',
            ),
          },
        );
        final source = _generate(doc);
        expect(source, contains('static ApiInterceptor apiKeyQueryAuth'));
        expect(source, contains('String apiKey'));
        expect(source, contains('String paramName'));
      },
    );

    test('no apiKey query scheme → no apiKeyQueryAuth in source', () {
      final source = _generate(_makeDoc());
      expect(source, isNot(contains('apiKeyQueryAuth')));
    });
  });

  // -------------------------------------------------------------------------
  // basicAuth factory
  // -------------------------------------------------------------------------
  group('basicAuth factory', () {
    test(
      'http/basic scheme → source contains static ApiInterceptor basicAuth',
      () {
        final doc = _makeDoc(
          securitySchemes: {
            'basicAuth': const SecurityScheme(
              name: 'basicAuth',
              type: 'http',
              scheme: 'basic',
            ),
          },
        );
        final source = _generate(doc);
        expect(source, contains('static ApiInterceptor basicAuth'));
        expect(source, contains('String username'));
        expect(source, contains('String password'));
      },
    );

    test('no basic scheme → no basicAuth in source', () {
      final source = _generate(_makeDoc());
      expect(source, isNot(contains('basicAuth')));
    });
  });

  // -------------------------------------------------------------------------
  // Interceptors wired
  // -------------------------------------------------------------------------
  group('interceptors wired', () {
    test('the transport is wrapped in the interceptors', () {
      final source = _generate(_makeDoc());
      expect(source, contains('_transport = ApiTransport.intercepted('));
      expect(source, contains('interceptors ?? const []'));
    });
  });

  // -------------------------------------------------------------------------
  // Duplicate scheme deduplication
  // -------------------------------------------------------------------------
  group('duplicate schemes', () {
    test('two bearer schemes → bearerAuth appears exactly once', () {
      // Duplicate schemes: only one factory emitted per type
      final doc = _makeDoc(
        securitySchemes: {
          'bearer1': const SecurityScheme(
            name: 'bearer1',
            type: 'http',
            scheme: 'bearer',
          ),
          'bearer2': const SecurityScheme(
            name: 'bearer2',
            type: 'http',
            scheme: 'bearer',
          ),
        },
      );
      final source = _generate(doc);
      final matches = RegExp(
        'static ApiInterceptor bearerAuth',
      ).allMatches(source);
      expect(
        matches.length,
        equals(1),
        reason: 'bearerAuth should appear once',
      );
    });
  });

  // -------------------------------------------------------------------------
  // No part directives
  // -------------------------------------------------------------------------
  group('no part directives', () {
    test('generated source does not contain "part " or "part of "', () {
      final source = _generate(_makeDoc());
      expect(source, isNot(contains('part ')));
      expect(source, isNot(contains('part of ')));
    });
  });

  // -------------------------------------------------------------------------
  // File header
  // -------------------------------------------------------------------------
  group('file header', () {
    test('first line is the GENERATED CODE banner', () {
      final source = _generate(_makeDoc());
      final lines = source.split('\n');
      expect(lines.first, equals('// GENERATED CODE - DO NOT MODIFY BY HAND'));
    });

    test('second line is the @dart=3.0 directive', () {
      final source = _generate(_makeDoc());
      final lines = source.split('\n');
      expect(lines[1], equals('// @dart=3.0'));
    });
  });

  // -------------------------------------------------------------------------
  // onWarning callbacks (P2-06)
  // -------------------------------------------------------------------------
  group('onWarning callbacks', () {
    test('keyword clientName triggers onWarning with escaped name', () {
      final warnings = <String>[];
      final config = _makeConfig(clientName: 'base');
      final generator = AggregatorGenerator(onWarning: warnings.add);
      generator.generate(_makeDoc(), config);
      expect(warnings, hasLength(1));
      expect(warnings.first, contains('"base"'));
      expect(warnings.first, contains('"base_"'));
    });

    test('non-keyword clientName does not trigger onWarning', () {
      final warnings = <String>[];
      final config = _makeConfig(clientName: 'ApiClient');
      final generator = AggregatorGenerator(onWarning: warnings.add);
      generator.generate(_makeDoc(), config);
      expect(warnings, isEmpty);
    });

    test('unknown auth scheme type triggers onWarning', () {
      final warnings = <String>[];
      final doc = _makeDoc(
        securitySchemes: {
          'mtls': const SecurityScheme(name: 'mtls', type: 'mutualTLS'),
        },
      );
      final config = _makeConfig();
      final generator = AggregatorGenerator(onWarning: warnings.add);
      generator.generate(doc, config);
      expect(warnings, hasLength(1));
      expect(warnings.first, contains('mutualTLS'));
    });

    test('oauth2 and openIdConnect schemes do not trigger onWarning', () {
      final warnings = <String>[];
      final doc = _makeDoc(
        securitySchemes: {
          'oauth': const SecurityScheme(name: 'oauth', type: 'oauth2'),
          'oidc': const SecurityScheme(name: 'oidc', type: 'openIdConnect'),
        },
      );
      AggregatorGenerator(onWarning: warnings.add).generate(doc, _makeConfig());
      expect(warnings, isEmpty);
    });

    test('known auth scheme does not trigger onWarning', () {
      final warnings = <String>[];
      final doc = _makeDoc(
        securitySchemes: {
          'bearerAuth': const SecurityScheme(
            name: 'bearerAuth',
            type: 'http',
            scheme: 'bearer',
          ),
        },
      );
      final config = _makeConfig();
      final generator = AggregatorGenerator(onWarning: warnings.add);
      generator.generate(doc, config);
      expect(warnings, isEmpty);
    });
  });

  // -------------------------------------------------------------------------
  // Idempotent output
  // -------------------------------------------------------------------------
  group('idempotent output', () {
    test('two calls with the same inputs produce identical string output', () {
      final doc = _makeDoc(
        operations: [
          _op('users', path: '/users'),
          _op('products', path: '/products'),
        ],
      );
      final source1 = _generate(doc);
      final source2 = _generate(doc);
      expect(source1, equals(source2));
    });
  });

  // -------------------------------------------------------------------------
  // Import path consistency (B2) — must match ServiceGenerator._tagToSnake()
  // ServiceGenerator: tag.trim().toLowerCase().replaceAll(RegExp(r'[\s\-]+'), '_')
  // -------------------------------------------------------------------------
  group('import path consistency (B2)', () {
    test(
      'tag "pet store" → import line is exactly: import \'services/pet_store_api.dart\';',
      () {
        // B2: space-separated tag → snake_case with underscore
        final doc = _makeDoc(operations: [_op('pet store')]);
        final source = _generate(doc);
        expect(source, contains("import 'services/pet_store_api.dart';"));
      },
    );

    test(
      'tag "Pet-Store" → import line is exactly: import \'services/pet_store_api.dart\';',
      () {
        // B2: hyphen-separated tag → snake_case with underscore
        final doc = _makeDoc(operations: [_op('Pet-Store')]);
        final source = _generate(doc);
        expect(source, contains("import 'services/pet_store_api.dart';"));
      },
    );

    test(
      'tag "PetStore" → import line is exactly: import \'services/petstore_api.dart\';',
      () {
        // B2: PascalCase tag → fully lowercase (no separator insertion)
        // ServiceGenerator._tagToSnake: tag.trim().toLowerCase() → 'petstore'
        final doc = _makeDoc(operations: [_op('PetStore')]);
        final source = _generate(doc);
        expect(source, contains("import 'services/petstore_api.dart';"));
      },
    );
  });
}

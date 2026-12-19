import 'package:dart_openapi_generator/src/model/spec_document.dart';
import 'package:dart_openapi_generator/src/parser/openapi_parser.dart';
import 'package:dart_openapi_generator/src/parser/source_map.dart';
import 'package:test/test.dart';

/// Parses `GET /things`, with [documentSecurity] on the document and
/// [operationSecurity] on the operation (each omitted when null).
List<SecurityRequirement> _security({
  Object? documentSecurity,
  Object? operationSecurity,
}) {
  final document = const OpenApiParser().parse({
    'openapi': '3.0.3',
    'info': {'title': 'Test', 'version': '1.0.0'},
    if (documentSecurity != null) 'security': documentSecurity,
    'paths': {
      '/things': {
        'get': {
          'operationId': 'getThings',
          if (operationSecurity != null) 'security': operationSecurity,
          'responses': {
            '204': {'description': 'ok'},
          },
        },
      },
    },
  }, const SourceMap({}));
  return document.operations.single.security;
}

Map<String, List<String>> _schemes(SecurityRequirement requirement) =>
    requirement.schemes;

void main() {
  group('OperationParser — security', () {
    test('no security anywhere means no requirement', () {
      expect(_security(), isEmpty);
    });

    test('the document-level security is the default', () {
      final security = _security(
        documentSecurity: [
          {'bearer': <String>[]},
        ],
      );
      expect(security.map(_schemes), [
        {'bearer': <String>[]},
      ]);
    });

    test('the operation-level security overrides the document-level one', () {
      final security = _security(
        documentSecurity: [
          {'bearer': <String>[]},
        ],
        operationSecurity: [
          {
            'oauth': ['read', 'write'],
          },
        ],
      );
      expect(security.map(_schemes), [
        {
          'oauth': ['read', 'write'],
        },
      ]);
    });

    test('`security: []` on the operation clears the document-level one', () {
      final security = _security(
        documentSecurity: [
          {'bearer': <String>[]},
        ],
        operationSecurity: <Object>[],
      );
      expect(security, isEmpty);
    });

    test('alternatives and the empty requirement are kept in order', () {
      final security = _security(
        operationSecurity: [
          <String, Object>{},
          {'a': <String>[]},
          {'b': <String>[]},
        ],
      );
      expect(security.map(_schemes), [
        <String, List<String>>{},
        {'a': <String>[]},
        {'b': <String>[]},
      ]);
    });

    test('a requirement combining several schemes keeps them together', () {
      final security = _security(
        operationSecurity: [
          {'a': <String>[], 'b': <String>[]},
        ],
      );
      expect(security, hasLength(1));
      expect(security.single.schemes.keys, ['a', 'b']);
    });

    test('a 3.2 additional operation has its own security', () {
      final document = const OpenApiParser().parse({
        'openapi': '3.2.0',
        'info': {'title': 'Test', 'version': '1.0.0'},
        'security': [
          {'doc': []},
        ],
        'paths': {
          '/things': {
            'get': {
              'operationId': 'getThings',
              'responses': {
                '204': {'description': 'ok'},
              },
            },
            'query': {
              'security': [
                {'own': []},
              ],
              'responses': {
                '204': {'description': 'ok'},
              },
            },
            'additionalOperations': {
              'PURGE': {
                'responses': {
                  '204': {'description': 'ok'},
                },
              },
            },
          },
        },
      }, const SourceMap({}));
      OperationItem op(String method) =>
          document.operations.singleWhere((op) => op.method == method);
      expect(op('query').security.single.schemes.keys, ['own']);
      expect(op('purge').security.single.schemes.keys, ['doc']);
    });
  });
}

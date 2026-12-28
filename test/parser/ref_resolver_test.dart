import 'package:dart_openapi_generator/src/model/openapi_parse_exception.dart';
import 'package:dart_openapi_generator/src/model/schema_object.dart';
import 'package:dart_openapi_generator/src/parser/ref_resolver.dart';
import 'package:dart_openapi_generator/src/parser/schema_parser.dart';
import 'package:dart_openapi_generator/src/parser/source_map.dart';
import 'package:test/test.dart';

Map<String, dynamic> _makeDoc({Map<String, dynamic> schemas = const {}}) => {
  'openapi': '3.0.3',
  'components': {'schemas': schemas},
  'paths': {},
};

(SchemaParser, RefResolver) _makeParser(Map<String, dynamic> doc) {
  final sourceMap = const SourceMap.empty();
  final resolver = RefResolver(doc, sourceMap);
  final parser = SchemaParser(sourceMap, resolver);
  return (parser, resolver);
}

void main() {
  group('RefResolver', () {
    test('resolves a simple \$ref to ObjectSchema', () {
      final doc = _makeDoc(
        schemas: {
          'User': {'type': 'object', 'properties': {}},
        },
      );
      final (_, resolver) = _makeParser(doc);
      final result = resolver.resolve('#/components/schemas/User', '#');
      expect(result, isA<ObjectSchema>());
    });

    test(
      'a percent-encoded schema \$ref names and caches the decoded target',
      () {
        final doc = _makeDoc(
          schemas: {
            'Item': {'type': 'object', 'properties': {}},
          },
        );
        final (_, resolver) = _makeParser(doc);
        final encoded = resolver.resolve('#/components/schemas/%49tem', '#');
        expect(encoded.name, 'Item');
        expect(
          identical(
            encoded,
            resolver.resolve('#/components/schemas/Item', '#'),
          ),
          isTrue,
        );
      },
    );

    test('memoizes: resolving same ref twice returns identical object', () {
      final doc = _makeDoc(
        schemas: {
          'User': {'type': 'object', 'properties': {}},
        },
      );
      final (_, resolver) = _makeParser(doc);
      final first = resolver.resolve('#/components/schemas/User', '#');
      final second = resolver.resolve('#/components/schemas/User', '#');
      expect(identical(first, second), isTrue);
    });

    test('requires a base path for a local file', () {
      final doc = _makeDoc();
      final (_, resolver) = _makeParser(doc);
      expectLater(
        () => resolver.resolve('./other.yaml#/components/schemas/User', '#'),
        throwsA(
          isA<OpenApiParseException>().having(
            (e) => e.message,
            'message',
            contains('input spec path'),
          ),
        ),
      );
    });

    test('cycle detection returns SchemaObject (not infinite loop)', () {
      final doc = _makeDoc(
        schemas: {
          'User': {
            'type': 'object',
            'properties': {
              'manager': {r'$ref': '#/components/schemas/User'},
            },
          },
        },
      );
      final (_, resolver) = _makeParser(doc);
      // Should complete without stack overflow
      expect(
        () => resolver.resolve('#/components/schemas/User', '#'),
        returnsNormally,
      );
    });

    test('throws for missing \$ref target', () {
      final doc = _makeDoc();
      final (_, resolver) = _makeParser(doc);
      expectLater(
        () => resolver.resolve('#/components/schemas/NonExistent', '#'),
        throwsA(isA<OpenApiParseException>()),
      );
    });

    group('resolveObject array segments (RFC 6901)', () {
      RefResolver resolver() => RefResolver({
        'openapi': '3.1.0',
        'x-items': [
          {'a': 1},
          {'b': 2},
          'text',
          {
            'nested': [
              {'c': 3},
            ],
          },
        ],
      }, const SourceMap.empty());

      test('a percent-encoded fragment is decoded first (RFC 6901 §6)', () {
        final r = RefResolver({
          'openapi': '3.1.0',
          'paths': {
            '/pets/{id}': {
              'get': {'operationId': 'getPet'},
            },
          },
        }, const SourceMap.empty());
        expect(r.resolveObject('#/paths/~1pets~1%7Bid%7D/get', '#'), {
          'operationId': 'getPet',
        });
      });

      for (final ref in ['#/x-items/%FF', '#/x-items/%C3', '#/x-items/%zz']) {
        test('a malformed escape in $ref fails as a parse error', () {
          expect(
            () => resolver().resolveObject(ref, '#'),
            throwsA(isA<OpenApiParseException>()),
          );
        });
      }

      test('a decimal index selects the element', () {
        expect(resolver().resolveObject('#/x-items/1', '#'), {'b': 2});
        expect(resolver().resolveObject('#/x-items/3/nested/0', '#'), {'c': 3});
      });

      for (final ref in [
        '#/x-items/01',
        '#/x-items/-1',
        '#/x-items/+1',
        '#/x-items/4',
        '#/x-items/-',
        '#/x-items/one',
        '#/x-items/99999999999999999999999999',
        '#/x-items/2',
      ]) {
        test('$ref fails', () {
          expect(
            () => resolver().resolveObject(ref, '#'),
            throwsA(isA<OpenApiParseException>()),
          );
        });
      }
    });
  });
}

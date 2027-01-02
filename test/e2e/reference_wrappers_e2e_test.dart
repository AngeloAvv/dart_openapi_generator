import 'package:dart_openapi_generator/src/http_client_type.dart';
import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// `allOf` and `anyOf` around a `$ref` to a component without a class are sent
/// as the plain `$ref`, through each HTTP client
/// (see `driver/reference_wrappers_driver.dart`).
void main() {
  final results = <HttpClientType, Map<String, Object?>>{};

  setUpAll(() async {
    await Future.wait([
      for (final client in HttpClientType.values)
        () async {
          final output = await generateFixture(
            'reference_wrappers.yaml',
            httpClient: client,
          );
          results[client] = Map<String, Object?>.from(
            await runGeneratedDriver(
                  output.files,
                  'reference_wrappers_driver.dart',
                )
                as Map,
          );
        }(),
    ]);
  });

  for (final client in HttpClientType.values) {
    group(client.name, () {
      Map<Object?, Object?> sent(String key) =>
          results[client]![key]! as Map<Object?, Object?>;

      test('parameters are sent as with a plain reference', () {
        final plain = sent('plain parameters');
        expect(plain['path'], '6f9619ff-8b86-4d01-b42d-00cf4fc964ff');
        for (final part in [
          'code=x+y',
          'day=2026-01-02',
          'moment=2026-01-02T03%3A04%3A05.000Z',
          'amount=12.5',
          'blob=%2B%2F%2F%2B',
          'tags=a',
          'tags=b',
          'sort=desc',
          'must=m',
        ]) {
          expect(plain['query'], contains(part));
        }
        expect(plain['headers'], [
          'h',
          '2026-01-02',
          '+//+',
          'a,b',
          'asc',
          'cCode=c; cAmount=12.5',
        ]);
        expect(sent('allOf parameters'), plain);
        expect(sent('anyOf parameters'), plain);
      });

      test('a null one is left out', () {
        expect(sent('nothing')['query'], ['']);
        expect(sent('nothing')['headers'], everyElement(isNull));
      });

      test('multipart properties are sent as with a plain reference', () {
        final plain = sent('plain form')['parts']! as List<Object?>;
        // One part for each property, and for each of the two items of a list.
        expect(plain, hasLength(20));
        for (final name in ['a.bin', 'b.bin', 'c.bin', 'd.bin', 'e.bin']) {
          expect(plain, contains(contains('filename="$name"')));
        }
        expect(sent('allOf form')['parts'], plain);
        expect(sent('anyOf form')['parts'], plain);
        expect(sent('empty form')['parts'] ?? const [], isEmpty);
      });

      test('a string beside another success is unchanged', () {
        expect(results[client]!['note'], 'note');
        expect(results[client]!['empty note'], '');
      });
    });
  }
}

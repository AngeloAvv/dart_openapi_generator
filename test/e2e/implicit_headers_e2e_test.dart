import 'dart:convert';

import 'package:dart_openapi_generator/src/http_client_type.dart';
import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// `Accept`, `Content-Type` and `Authorization` header parameters, through each
/// HTTP client (see `driver/implicit_headers_driver.dart`).
void main() {
  final results = <HttpClientType, Map<String, Object?>>{};
  late String service;

  setUpAll(() async {
    await Future.wait([
      for (final client in HttpClientType.values)
        () async {
          final output = await generateFixture(
            'implicit_headers.yaml',
            httpClient: client,
          );
          if (client == HttpClientType.dio) {
            service = output.files['services/default_api.dart']!;
          }
          results[client] = Map<String, Object?>.from(
            await runGeneratedDriver(
                  output.files,
                  'implicit_headers_driver.dart',
                )
                as Map,
          );
        }(),
    ]);
  });

  test('the three headers are never required, nor defaulted', () {
    final method = methodSource(service, 'sendJson');
    for (final parameter in ['accept', 'contentType', 'authorization']) {
      expect(method, contains('String? $parameter,'));
    }
    expect(method, isNot(contains('application/xml')));
    expect(
      methodSource(service, 'getBasic'),
      contains('String? authorization'),
    );
  });

  test('those of the query and of cookies are not affected', () {
    final method = methodSource(service, 'getElsewhere');
    expect(method, contains('required String accept,'));
    expect(method, contains('required String authorization,'));
    expect(method, contains("String? contentType = 'a',"));
  });

  for (final client in HttpClientType.values) {
    group(client.name, () {
      Map<Object?, Object?> result(String key) {
        final value = results[client]![key];
        expect(value, isA<Map<Object?, Object?>>(), reason: '$value');
        return value! as Map<Object?, Object?>;
      }

      test('omitted, the headers are those of the media type and of the '
          'interceptor', () {
        final omitted = result('omitted');
        expect(omitted['content-type'], 'application/json');
        expect(omitted['authorization'], 'Bearer token');
        expect(omitted['accept'], isNot('application/xml'));
        expect(jsonDecode(omitted['body']! as String), {'a': 'b'});
        expect(result('stream')['accept'], 'application/jsonl');
        expect(result('basic')['authorization'], 'Basic dXNlcjpwYXNz');
        expect(result('oauth')['authorization'], 'Bearer oauth');
        expect(result('key')['authorization'], 'Own');
      });

      test('a value that is passed wins, and is sent once', () {
        final passed = result('passed');
        expect(passed['accept'], 'text/csv');
        expect(passed['content-type'], 'application/vnd.example+json');
        expect(passed['authorization'], 'Custom abc');
        expect(jsonDecode(passed['body']! as String), {'a': 'b'});
        expect(result('passed text')['content-type'], 'text/plain');
        expect(jsonDecode(result('passed text')['body']! as String), {
          'a': 'b',
        });
        expect(
          result('form')['content-type'],
          'application/x-www-form-urlencoded; charset=utf-8',
        );
        expect(result('form')['body'], 'a=b');
        expect(result('form as json')['content-type'], 'application/json');
        expect(result('form as json')['body'], 'a=b');
        expect(result('stream passed')['accept'], 'application/x-ndjson');
        expect(result('basic passed')['authorization'], 'Custom ghi');
      });

      test('the headers argument wins over all of them', () {
        final values = result('headers argument');
        expect(values['accept'], 'text/html');
        expect(values['authorization'], 'Custom def');
        expect(values['content-type'], 'application/json; v=2');
        expect(result('oauth passed')['authorization'], 'Custom jkl');
        // Only the call without one asked for a token.
        expect(results[client]!['tokens'], 1);
      });

      test('a multipart type without a boundary gets the one of the body', () {
        for (final (key, type) in [
          ('multipart', 'multipart/form-data'),
          ('multipart mixed', 'multipart/mixed'),
          ('multipart again', 'multipart/mixed'),
          ('multipart form-data', 'multipart/form-data'),
          ('multipart boundary', 'multipart/form-data'),
          ('multipart other', 'multipart/form-data'),
          ('multipart parameter', 'multipart/form-data; charset=utf-8'),
        ]) {
          final sent = result(key);
          final header = sent['content-type']! as String;
          expect(header, startsWith('$type; boundary='), reason: key);
          final boundary = header.split('boundary=').last;
          expect(sent['body'], contains('--$boundary\r\n'), reason: key);
          expect(sent['body'], contains('name="a"\r\n\r\nb\r\n'), reason: key);
        }
      });

      test('API keys in other headers replace, as before', () {
        expect(result('key')['x-api-key'], 'secret');
        expect(result('key as authorization')['authorization'], 'the key');
        expect(
          result('key as authorization passed')['authorization'],
          'Custom mno',
        );
        expect(result('two interceptors')['authorization'], 'Bearer first');
      });

      test('query and cookie parameters are sent', () {
        final values = result('elsewhere');
        expect(values['query'], 'Accept=q&Content-Type=a');
        expect(values['cookie'], 'Authorization=c');
        expect(values['authorization'], 'Bearer token');
      });
    });
  }
}

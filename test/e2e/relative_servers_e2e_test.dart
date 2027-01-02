import 'dart:io';

import 'package:dart_openapi_generator/src/http_client_type.dart';
import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// Relative servers of path items and operations, through each HTTP client
/// (see `driver/relative_servers_driver.dart`).
void main() {
  final results = <HttpClientType, Map<String, String>>{};
  late String service;

  setUpAll(() async {
    final driver =
        File(
          await fixturePath('../e2e/driver/relative_servers_driver.dart'),
        ).readAsStringSync();
    await Future.wait([
      for (final client in HttpClientType.values)
        () async {
          final output = await generateFixture(
            'relative_servers.yaml',
            httpClient: client,
          );
          if (client == HttpClientType.dio) {
            service = output.files['services/default_api.dart']!;
          }
          results[client] = Map<String, String>.from(
            await runGeneratedSource(
                  output.files,
                  client == HttpClientType.dio
                      ? driver
                      : driver.replaceAll('DioTransport', 'HttpTransport'),
                )
                as Map,
          );
        }(),
    ]);
  });

  test('only a relative server is carried by the request', () {
    expect(requestSource(service, 'rootRelative'), contains("server: '/v2'"));
    expect(requestSource(service, 'network'), contains('server: '));
    expect(requestSource(service, 'none'), isNot(contains('server: ')));
    expect(requestSource(service, 'absolute'), isNot(contains('server: ')));
    expect(
      requestSource(service, 'absolute'),
      contains("path: 'https://files.example.com/api/absolute'"),
    );
  });

  const root = '/v2/root/a%2Fb?r=c//d:e&q=x+y';

  for (final client in HttpClientType.values) {
    group(client.name, () {
      void expectUrls(String base, Map<String, String> expected) {
        for (final MapEntry(:key, :value) in expected.entries) {
          expect(results[client]!['$base $key'], value, reason: '$base $key');
        }
      }

      test('a server is resolved against the base URL', () {
        for (final (base, relative) in [('/v1', '/v2'), ('/v1/', '/v1/v2')]) {
          expect(
            results[client]!.keys.where(
              (k) => k.startsWith('$base ') && k.endsWith('error'),
            ),
            isEmpty,
          );
          for (final phase in ['resolved', 'sent']) {
            expectUrls(base, {
              'root $phase': root,
              'bare $phase': '$relative/bare',
              'dot $phase': '$relative/dot',
              'up $phase': '/v2/up',
              'slash $phase': '/slash',
              'variable $phase': '/v3/variable',
              'none $phase': '/v1/none',
            });
          }
          expectUrls(base, {
            'network resolved': 'http://other.example.com/api/network',
            'absolute resolved': 'https://files.example.com/api/absolute',
          });
        }
      });

      test('an interceptor restores the path prefix of a proxy', () {
        expectUrls('proxy', {
          'root': '/proxy$root',
          'network': 'http://other.example.com/api/network',
          'none': '/proxy/v1/none',
        });
      });

      test('a relative or empty base URL is not joined twice', () {
        // Dio takes no relative base URL outside a browser.
        final bases =
            client == HttpClientType.dio ? [''] : ['', '/api', '/api/'];
        for (final base in bases) {
          final under = base == '/api/' ? '/api/v2' : '/v2';
          expectUrls(base, {
            'root resolved': root,
            'bare resolved': base.isEmpty ? 'v2/bare' : '$under/bare',
            'network resolved': '//other.example.com/api/network',
          });
        }
      });
    });
  }
}

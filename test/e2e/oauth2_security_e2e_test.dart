import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixtures.dart';

/// Runs the code generated from `oauth2_security.yaml` against a canned Dio
/// adapter (see `driver/oauth2_driver.dart`): `oauth2Auth` fetches its token
/// asynchronously, passes it the scopes the operation requires, and only
/// serves the operations that require its scheme.
void main() {
  late Map<Object?, Object?> found;
  late Map<Object?, Object?> seen;

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('oauth2_security_e2e');
    addTearDown(() => dir.delete(recursive: true));

    final generated = await generateFixture('oauth2_security.yaml');
    expect(generated.warnings.where((w) => w.contains('auth scheme')), isEmpty);
    for (final MapEntry(:key, :value) in generated.files.entries) {
      File(p.join(dir.path, 'generated', key))
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
    }
    final driver = p.join(p.dirname(await fixturePath('')), 'e2e', 'driver');
    final main = File(
      p.join(driver, 'oauth2_driver.dart'),
    ).copySync(p.join(dir.path, 'main.dart'));

    final port = ReceivePort();
    final errors = ReceivePort();
    await Isolate.spawnUri(
      main.uri,
      const [],
      port.sendPort,
      packageConfig: await Isolate.packageConfig,
      onError: errors.sendPort,
    );
    final message = await Future.any([
      port.first,
      errors.first.then((error) => throw StateError('Driver failed: $error')),
    ]);
    port.close();
    errors.close();
    found = Map<Object?, Object?>.from(message as Map);
    seen = Map<Object?, Object?>.from(found['seen'] as Map);
  });

  Object? authorization(String path) =>
      (seen[path] as Map<Object?, Object?>)['authorization'];

  test('an operation with `security: []` is sent without a token', () {
    expect(authorization('/login'), isNull);
  });

  test('the token comes from the provider, with the document scopes', () {
    expect(authorization('/me'), 'Bearer tok-read');
  });

  test('the provider receives the scopes of the operation', () {
    expect(authorization('/posts'), 'Bearer tok-read+write');
  });

  test('the scopes of alternative requirements are merged without repeats', () {
    expect(authorization('/drafts'), 'Bearer tok-read+write');
  });

  test('an openIdConnect scheme is served through the scheme parameter', () {
    expect(authorization('/profile'), 'Bearer oidc-tok');
  });

  test('a scheme is only served for the operations that require it', () {
    // The `oauth` interceptor ran for /me, /posts and /drafts only.
    expect(found['scopes'], [
      ['read'],
      ['read', 'write'],
      ['read', 'write'],
    ]);
  });

  test('a failing token provider fails the request with its error', () {
    expect(seen, isNot(contains('/broken')));
    expect(found['failureIsProviderError'], isTrue);
  });
}

import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixtures.dart';

/// Runs the code generated from `lenient_union.yaml`, in lenient mode, against
/// a canned Dio adapter (see `driver/security_driver.dart`): a payload carrying
/// a discriminator value the client does not know decodes into `UnknownMarket`
/// instead of failing the whole response.
void main() {
  late Map<Object?, Object?> found;

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('operation_security_e2e');
    addTearDown(() => dir.delete(recursive: true));

    final generated = await generateFixture('operation_security.yaml');
    for (final MapEntry(:key, :value) in generated.files.entries) {
      File(p.join(dir.path, 'generated', key))
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
    }
    final driver = p.join(p.dirname(await fixturePath('')), 'e2e', 'driver');
    final main = File(
      p.join(driver, 'security_driver.dart'),
    ).copySync(p.join(dir.path, 'main.dart'));

    final port = ReceivePort();
    final errors = ReceivePort();
    await Isolate.spawnUri(
      main.uri,
      const [],
      port.sendPort,
      // Resolves `package:dio` with this package's configuration.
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
  });

  Map<Object?, Object?> sent(String path) =>
      found[path] as Map<Object?, Object?>;

  test('an operation with `security: []` is sent without credentials', () {
    expect(sent('/login'), {'authorization': null, 'apiKey': null});
  });

  test('an operation without `security` gets the document-level one', () {
    expect(sent('/me'), {'authorization': 'Bearer tok', 'apiKey': null});
  });

  test('an operation overrides the document-level security', () {
    expect(sent('/reports'), {'authorization': null, 'apiKey': 'key'});
  });

  test('a requirement combining several schemes sends all of them', () {
    expect(sent('/audit'), {'authorization': 'Bearer tok', 'apiKey': 'key'});
  });

  test('optional security still sends the credentials that are configured', () {
    expect(sent('/feed'), {'authorization': 'Bearer tok', 'apiKey': null});
  });

  test('alternative requirements send the schemes of every alternative', () {
    expect(sent('/legacy'), {
      'authorization': 'Basic dXNlcjpwYXNz',
      'apiKey': 'key',
    });
  });
}

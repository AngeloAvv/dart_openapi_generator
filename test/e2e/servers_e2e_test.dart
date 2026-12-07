import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixtures.dart';

/// Compiles and runs the code generated from `servers.yaml` (see
/// `driver/servers_driver.dart`) against a recording Dio adapter: the URL each
/// operation is really sent to, and the server helpers of the client.
void main() {
  late Map<String, Object?> results;

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('servers_e2e');
    addTearDown(() => dir.delete(recursive: true));

    final generated = await generateFixture('servers.yaml');
    for (final MapEntry(:key, :value) in generated.files.entries) {
      File(p.join(dir.path, 'generated', key))
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
    }
    final driver = p.join(p.dirname(await fixturePath('')), 'e2e', 'driver');
    final main = File(
      p.join(driver, 'servers_driver.dart'),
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
    results = Map<String, Object?>.from(message as Map);
  });

  test('an operation without servers keeps the client base URL', () {
    expect((results['urls'] as List)[0], '/ping');
  });

  test('operations under a path-level server go to that host', () {
    expect((results['urls'] as List)[1], 'https://files.example.com/files');
  });

  test('an operation-level server wins over the path-level one', () {
    expect(
      (results['urls'] as List)[2],
      'https://acme.reports.example.com/reports',
    );
  });

  test('every top-level server is exposed, variables at their default', () {
    expect(results['servers'], [
      'https://eu.api.example.com:443/v1',
      'https://sandbox.example.com/v1',
    ]);
  });

  test('a server with variables can be built with other values', () {
    expect(results['server0 default'], 'https://eu.api.example.com:443/v1');
    expect(results['server0 us'], 'https://us.api.example.com:8443/v1');
  });
}

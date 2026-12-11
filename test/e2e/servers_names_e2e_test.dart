import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixtures.dart';

/// Compiles and runs the code generated from `servers_names.yaml` (see
/// `driver/servers_names_driver.dart`): names that clash with the members of the
/// generated client must be allocated apart.
void main() {
  late Map<String, Object?> results;

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('servers_names_e2e');
    addTearDown(() => dir.delete(recursive: true));

    final generated = await generateFixture('servers_names.yaml');
    for (final MapEntry(:key, :value) in generated.files.entries) {
      File(p.join(dir.path, 'generated', key))
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
    }
    final driver = p.join(p.dirname(await fixturePath('')), 'e2e', 'driver');
    final main = File(
      p.join(driver, 'servers_names_driver.dart'),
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

  test('a tag named like a client member gets another field name', () {
    expect(results['tagFields'], ['ServersApi', 'Server0Api']);
  });

  test('enum types and constants of colliding names are unique', () {
    expect(results['server0'], 'https://example.com/b/d/in!/x');
    expect(results['default'], 'https://example.com/a/c/value/x');
  });

  test('server enum types do not take the name of a service class', () {
    expect(results['regionService'], 'ApiClientServer1RegionApi');
  });

  test('placeholders with a dollar sign are substituted', () {
    expect(results['server1'], 'https://example.com/us/x/one/two');
    expect(results['default1'], 'https://example.com/eu/r/p/q');
  });
}

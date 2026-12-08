import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixtures.dart';

/// Compiles and runs the code generated from `descriptions.yaml` (see
/// `driver/descriptions_driver.dart`): doc comments built from multi-line and
/// special-character descriptions must leave the generated code valid.
void main() {
  late Map<String, Object?> results;

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('descriptions_e2e');
    addTearDown(() => dir.delete(recursive: true));

    final generated = await generateFixture('descriptions.yaml');
    for (final MapEntry(:key, :value) in generated.files.entries) {
      File(p.join(dir.path, 'generated', key))
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
    }
    final driver = p.join(p.dirname(await fixturePath('')), 'e2e', 'driver');
    final main = File(
      p.join(driver, 'descriptions_driver.dart'),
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

  test('documented models compile and decode', () {
    expect(results['user email'], 'a@example.com');
    expect(results['user role'], 'admin');
    expect(results['user json'], containsPair('id', 'u1'));
    expect(results['notes text'], 'hello');
    expect(results['pet'], 'Cat');
  });
}

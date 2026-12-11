import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixtures.dart';

/// Compiles and runs the code generated from `non_component_refs.yaml` (see
/// `driver/non_component_refs_driver.dart`): `$ref`s into `$defs` and into
/// nested properties must produce generated classes.
void main() {
  late Map<String, Object?> results;
  late Map<String, String> files;

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('non_component_refs_e2e');
    addTearDown(() => dir.delete(recursive: true));

    final generated = await generateFixture('non_component_refs.yaml');
    files = generated.files;
    for (final MapEntry(:key, :value) in files.entries) {
      File(p.join(dir.path, 'generated', key))
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
    }
    final driver = p.join(p.dirname(await fixturePath('')), 'e2e', 'driver');
    final main = File(
      p.join(driver, 'non_component_refs_driver.dart'),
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

  test(r'a $defs target becomes a class named after its pointer', () {
    expect(results['billing'], 'Main St');
    expect(results['shipping'], 'Side St');
    expect(
      files.values.where((f) => f.contains('class OrderAddress2 ')),
      hasLength(1),
    );
  });

  test('a name taken by a component is disambiguated', () {
    expect(
      files.values.where((f) => f.contains('class OrderAddress ')),
      hasLength(1),
    );
  });

  test('a pointer into a property reuses that property as a class', () {
    expect(results['contact'], 'a@example.com');
  });

  test(r'a recursive $defs schema round-trips', () {
    expect(results['line'], 'x');
    expect(results['next'], 'y');
    expect((results['roundTrip'] as Map)['billing'], {'street': 'Main St'});
  });
}

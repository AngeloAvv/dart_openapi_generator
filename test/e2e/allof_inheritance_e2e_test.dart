import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixtures.dart';

/// Compiles and runs the code generated from `allof_inheritance.yaml` (see
/// `driver/allof_driver.dart`): a three-level `allOf` hierarchy only decodes
/// and encodes its inherited properties if the generated class declares them.
void main() {
  late Map<String, Object?> results;

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('allof_e2e');
    addTearDown(() => dir.delete(recursive: true));

    final generated = await generateFixture('allof_inheritance.yaml');
    for (final MapEntry(:key, :value) in generated.files.entries) {
      File(p.join(dir.path, 'generated', key))
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
    }
    final driver = p.join(p.dirname(await fixturePath('')), 'e2e', 'driver');
    final main = File(
      p.join(driver, 'allof_driver.dart'),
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

  test('a grandchild decodes the properties of every ancestor', () {
    expect(results['dog id'], 'd1');
    expect(results['dog name'], 'Rex');
    expect(results['dog bark'], isTrue);
  });

  test('a grandchild encodes the properties of every ancestor', () {
    expect(results['dog json'], {'id': 'd1', 'name': 'Rex', 'bark': true});
  });

  test('a parent that extends another schema keeps its own ancestors', () {
    expect(results['pet json'], {'id': 'p1', 'name': 'Tom'});
  });

  test('additionalProperties of a member is kept', () {
    expect(results['collar color'], 'red');
    expect(results['collar extra'], {'weight': 3});
  });
}

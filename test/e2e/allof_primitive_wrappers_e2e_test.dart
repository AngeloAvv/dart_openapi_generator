import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixtures.dart';

/// Compiles and runs the code generated from `allof_primitive_wrappers.yaml`
/// (see `driver/allof_primitive_wrappers_driver.dart`).
void main() {
  late Map<String, Object?> results;

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp(
      'allof_primitive_wrappers_e2e',
    );
    addTearDown(() => dir.delete(recursive: true));

    final generated = await generateFixture('allof_primitive_wrappers.yaml');
    for (final MapEntry(:key, :value) in generated.files.entries) {
      File(p.join(dir.path, 'generated', key))
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
    }
    final driver = p.join(p.dirname(await fixturePath('')), 'e2e', 'driver');
    final main = File(
      p.join(driver, 'allof_primitive_wrappers_driver.dart'),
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

  test('an allOf around a primitive component is that primitive', () {
    expect(results['name'], 'ada');
    expect(results['maybeName'], isNull);
  });

  test('an alias of an alias of a primitive is that primitive', () {
    expect(results['alias2'], 'bob');
    expect(results['names'], ['cy', 'di']);
  });

  test('an allOf around a date-time component is a DateTime', () {
    expect(results['stamp'], '2026-01-02T03:04:05.000Z');
  });

  test('a union with a non-object branch is decoded uncast', () {
    expect(results['shape'], 'string:square');
    expect(results['maybeShape'], 'circle:2.5');
  });

  test('every wrapper is encoded as the primitive or the union', () {
    expect(results['holder json'], {
      'alias2': 'bob',
      'maybeShape': {'radius': 2.5},
      'name': 'ada',
      'names': ['cy', 'di'],
      'shape': 'square',
      'stamp': '2026-01-02T03:04:05.000Z',
      'stamps': ['2026-01-02T03:04:05.000Z'],
    });
    expect(results['stamp map json'], {
      'additionalProperties': {'start': '2026-01-02T03:04:05.000Z'},
    });
  });
}

import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixtures.dart';

/// Compiles and runs the code generated from `read_write_only.yaml` (see
/// `driver/read_write_only_driver.dart`).
void main() {
  late Map<String, Object?> results;

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('read_write_only_e2e');
    addTearDown(() => dir.delete(recursive: true));

    final generated = await generateFixture('read_write_only.yaml');
    for (final MapEntry(:key, :value) in generated.files.entries) {
      File(p.join(dir.path, 'generated', key))
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
    }
    final driver = p.join(p.dirname(await fixturePath('')), 'e2e', 'driver');
    final main = File(
      p.join(driver, 'read_write_only_driver.dart'),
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

  test(
    'a readOnly property is neither required nor sent; a writeOnly one is required to build',
    () {
      expect(results['request json'], {
        'email': 'a@example.com',
        'password': 's3cret',
      });
      expect(results['round trip json'], {
        'email': 'a@example.com',
        'password': 'x',
      });
    },
  );

  test('a response without its writeOnly property decodes', () {
    expect(results['response id'], '1');
    expect(results['response password'], isNull);
    expect(results['copy password'], isNull);
  });

  test('a required writeOnly binary property is sent in a multipart body', () {
    expect(results['file parts'], ['file']);
  });

  test('a required readOnly property still decides a oneOf dispatch', () {
    expect(results['success'], endsWith('Success'));
    expect(results['failure'], endsWith('Failure'));
    expect(results['missing readOnly'], 'threw');
  });
}

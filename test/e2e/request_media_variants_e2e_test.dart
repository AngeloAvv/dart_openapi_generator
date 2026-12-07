import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixtures.dart';

/// Compiles and runs the code generated from `request_media_variants.yaml`
/// (see `driver/request_media_variants_driver.dart`): every request media type
/// of an operation must be usable, and sent with its own encoding.
void main() {
  late Map<String, Object?> results;

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('request_media_e2e');
    addTearDown(() => dir.delete(recursive: true));

    final generated = await generateFixture('request_media_variants.yaml');
    for (final MapEntry(:key, :value) in generated.files.entries) {
      File(p.join(dir.path, 'generated', key))
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
    }
    final driver = p.join(p.dirname(await fixturePath('')), 'e2e', 'driver');
    final main = File(
      p.join(driver, 'request_media_variants_driver.dart'),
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

  List<Map> requests() => [
    for (final r in results['requests'] as List) Map.from(r as Map),
  ];

  test('the plain method sends JSON and decodes the response', () {
    expect(results['created'], 'created');
    expect(requests()[0]['contentType'], startsWith('application/json'));
    expect(requests()[0]['body'], '{"count":1,"name":"a"}');
  });

  test('the Form variant url-encodes the body', () {
    expect(
      requests()[1]['contentType'],
      startsWith('application/x-www-form-urlencoded'),
    );
    expect(requests()[1]['body'], 'count=2&name=b');
  });

  test('the Multipart variant sends the file', () {
    expect(requests()[2]['contentType'], startsWith('multipart/form-data'));
    expect(requests()[2]['body'], contains('filename="c.txt"'));
  });

  test('the OctetStream variant sends the bytes as they are', () {
    expect(requests()[3]['contentType'], 'application/octet-stream');
    expect(requests()[3]['body'], '\x01\x02\x03');
  });

  test('inline schemas get a model per media type', () {
    expect(requests()[4]['body'], '{"text":"x"}');
    expect(requests()[5]['contentType'], startsWith('application/x-www'));
    expect(requests()[5]['body'], 'pinned=true&text=y');
  });
}

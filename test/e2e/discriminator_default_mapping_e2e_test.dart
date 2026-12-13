import 'dart:io';
import 'dart:isolate';

import 'package:dart_openapi_generator/src/unknown_discriminator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixtures.dart';

/// Runs the code generated from `discriminator_default_mapping.yaml`, in
/// lenient mode, against a canned Dio adapter (see
/// `driver/default_mapping_driver.dart`): a missing or unmapped discriminator
/// value decodes into the `defaultMapping` schema, on a `oneOf` and on an
/// `allOf` base, and no `Unknown` variant is generated.
void main() {
  late Map<String, Object?> found;
  late Map<String, String> files;

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('default_mapping_e2e');
    addTearDown(() => dir.delete(recursive: true));

    final generated = await generateFixture(
      'discriminator_default_mapping.yaml',
      unknownDiscriminator: UnknownDiscriminator.lenient,
    );
    files = generated.files;
    for (final MapEntry(:key, :value) in generated.files.entries) {
      File(p.join(dir.path, 'generated', key))
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
    }
    final driver = p.join(p.dirname(await fixturePath('')), 'e2e', 'driver');
    final main = File(
      p.join(driver, 'default_mapping_driver.dart'),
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
    found = Map<String, Object?>.from(message as Map);
  });

  test('a oneOf decodes an unmapped or missing value into the default', () {
    expect(found['shapes'], [
      'circle:2',
      'generic:hexagon:six',
      'generic:null:no kind',
      'generic:null:null kind',
      'square:4',
    ]);
  });

  test('an allOf base decodes an unmapped or missing value likewise', () {
    expect(found['animals'], [
      'dog:true',
      'cat:9',
      'other:ferret:mustelid',
      'other:null:unknown',
    ]);
    expect(found['defaultIsTypedAsOther'], isTrue);
  });

  test('defaultMapping wins over lenient: no Unknown variant is generated', () {
    expect(files.values.join(), isNot(contains('UnknownShape')));
    expect(files.values.join(), isNot(contains('UnknownAnimal')));
  });
}

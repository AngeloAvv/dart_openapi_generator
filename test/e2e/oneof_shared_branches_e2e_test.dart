import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixtures.dart';

/// Compiles and runs the code generated from `oneof_shared_branches.yaml`
/// (see `driver/shared_branches_driver.dart`). Two unions listing the same
/// branches make each branch implement both: a text assertion on the source
/// cannot tell whether the `fromJson` of the discriminated one still compiles.
void main() {
  late Map<String, Object?> results;

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('shared_branches_e2e');
    addTearDown(() => dir.delete(recursive: true));

    final generated = await generateFixture('oneof_shared_branches.yaml');
    for (final MapEntry(:key, :value) in generated.files.entries) {
      File(p.join(dir.path, 'generated', key))
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
    }
    final driver = p.join(p.dirname(await fixturePath('')), 'e2e', 'driver');
    final main = File(
      p.join(driver, 'shared_branches_driver.dart'),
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

  test('a discriminated union decodes the variant it names', () {
    expect(results['pet cat'], 'Cat');
    expect(results['pet dog'], 'Dog');
  });

  test('a second discriminated union over the same branches decodes too', () {
    expect(results['zoo dog'], 'Dog');
  });

  test('a union sharing a single branch keeps decoding', () {
    expect(results['fish goldfish'], 'Goldfish');
    expect(results['fish cat'], 'Cat');
  });

  test('a union without discriminator decodes by trying the variants', () {
    expect(results['plain'], 'Cat');
  });

  test('a variant is a member of every union that lists it', () {
    expect(results['cat is plain'], isTrue);
    expect(results['cat is zoo'], isTrue);
    expect(results['cat lives'], 9);
  });

  test('an unknown discriminator value is still rejected', () {
    expect(
      results['unknown'],
      allOf(contains('Unknown Pet discriminator value'), contains('Bird')),
    );
  });
}

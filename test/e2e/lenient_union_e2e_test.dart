import 'dart:io';
import 'dart:isolate';

import 'package:dart_openapi_generator/src/unknown_discriminator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixtures.dart';

/// Runs the code generated from `lenient_union.yaml`, in lenient mode, against
/// a canned Dio adapter (see `driver/lenient_driver.dart`): a payload carrying
/// a discriminator value the client does not know decodes into `UnknownMarket`
/// instead of failing the whole response.
void main() {
  late Map<String, Object?> found;

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('lenient_union_e2e');
    addTearDown(() => dir.delete(recursive: true));

    final generated = await generateFixture(
      'lenient_union.yaml',
      unknownDiscriminator: UnknownDiscriminator.lenient,
    );
    for (final MapEntry(:key, :value) in generated.files.entries) {
      File(p.join(dir.path, 'generated', key))
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
    }
    final driver = p.join(p.dirname(await fixturePath('')), 'e2e', 'driver');
    final main = File(
      p.join(driver, 'lenient_driver.dart'),
    ).copySync(p.join(dir.path, 'main.dart'));

    final port = ReceivePort();
    final errors = ReceivePort();
    await Isolate.spawnUri(
      main.uri,
      const [],
      port.sendPort,
      // Resolves `package:dio` with this package's configuration.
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

  test('a list of unions decodes the known elements and keeps the unknown', () {
    expect(found['markets'], ['football:2', 'unknown:basketball', 'tennis:5']);
  });

  test('a single union property decodes like a list element', () {
    expect(found['main'], 'tennis:3');
  });

  test('UnknownMarket keeps the payload as received', () {
    expect(found['unknownJson'], {
      'kind': 'basketball',
      'points': 102,
      'quarters': [
        {'n': 1, 'score': 24},
        {'n': 2, 'score': 30},
      ],
    });
  });

  test('toJson round-trips the unknown element untouched', () {
    final json = found['roundTrip'] as Map;
    expect(json['markets'], [
      {'goals': 2, 'kind': 'football'},
      {
        'kind': 'basketball',
        'points': 102,
        'quarters': [
          {'n': 1, 'score': 24},
          {'n': 2, 'score': 30},
        ],
      },
      {'kind': 'tennis', 'sets': 5},
    ]);
  });

  test('equality and hashCode compare the payload deeply', () {
    expect(found['equalToCopy'], isTrue);
    expect(found['sameHash'], isTrue);
    expect(found['notEqualToOther'], isFalse);
  });

  test('a missing or null discriminator is still rejected', () {
    expect(found['missingDiscriminator'], 'ArgumentError');
    expect(found['nullDiscriminator'], 'ArgumentError');
  });
}

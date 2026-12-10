import 'dart:io';
import 'dart:isolate';

import 'package:dart_openapi_generator/src/unknown_discriminator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'fixtures.dart';

/// A fixture an end-to-end driver imports: the code generated from
/// [fixture] (a file of `test/fixtures/`) is written to [folder], next to the
/// driver, with the given generator options.
final class DriverFixture {
  final String fixture;
  final String folder;
  final UnknownDiscriminator unknownDiscriminator;
  final List<String> lenientUnions;

  const DriverFixture(
    this.fixture,
    this.folder, {
    this.unknownDiscriminator = UnknownDiscriminator.strict,
    this.lenientUnions = const [],
  });
}

/// Generates [fixtures] into a temporary directory, copies the driver
/// [driver] (a file of `test/e2e/driver/`) next to them as `main.dart`, runs
/// it in its own isolate, and returns the one message it sends back.
///
/// The drivers are not analyzed in place (see `analysis_options.yaml`): they
/// import code that exists only once generated. Call this from `setUpAll`;
/// the directory is deleted when the group's tests are done, and an error in
/// the driver, at compile time or at run time, fails the call.
Future<Object?> runDriver(String driver, List<DriverFixture> fixtures) async {
  final dir = await Directory.systemTemp.createTemp(
    p.basenameWithoutExtension(driver),
  );
  addTearDown(() => dir.delete(recursive: true));

  for (final fixture in fixtures) {
    final generated = await generateFixture(
      fixture.fixture,
      unknownDiscriminator: fixture.unknownDiscriminator,
      lenientUnions: fixture.lenientUnions,
    );
    for (final MapEntry(:key, :value) in generated.files.entries) {
      File(p.join(dir.path, fixture.folder, key))
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
    }
  }
  final drivers = p.join(p.dirname(await fixturePath('')), 'e2e', 'driver');
  final main = File(
    p.join(drivers, driver),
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
  try {
    return await Future.any([
      port.first,
      errors.first.then((error) => throw StateError('Driver failed: $error')),
    ]);
  } finally {
    port.close();
    errors.close();
  }
}

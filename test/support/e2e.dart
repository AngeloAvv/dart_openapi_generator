import 'dart:io';
import 'dart:isolate';

import 'package:dart_openapi_generator/src/date_type.dart';
import 'package:dart_openapi_generator/src/unknown_discriminator.dart';
import 'package:path/path.dart' as p;

import 'fixtures.dart';

/// A fixture an end-to-end driver imports: the code generated from
/// [fixture] (a file of `test/fixtures/`) is written to [folder], next to the
/// driver, with the given generator options.
final class DriverFixture {
  final String fixture;
  final String folder;
  final DateType dateType;
  final UnknownDiscriminator unknownDiscriminator;
  final List<String> lenientUnions;

  const DriverFixture(
    this.fixture,
    this.folder, {
    this.dateType = DateType.dateTime,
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
/// an error in the driver, at compile time or at run time, fails the call.
Future<Object?> runDriver(String driver, List<DriverFixture> fixtures) async {
  final files = <String, String>{};
  for (final fixture in fixtures) {
    final generated = await generateFixture(
      fixture.fixture,
      dateType: fixture.dateType,
      unknownDiscriminator: fixture.unknownDiscriminator,
      lenientUnions: fixture.lenientUnions,
    );
    for (final MapEntry(:key, :value) in generated.files.entries) {
      files[p.join(fixture.folder, key)] = value;
    }
  }
  return _runInIsolate(files, driver);
}

/// Writes the generated [files] next to the driver `test/e2e/driver/<driver>`,
/// runs it in its own isolate and returns what it sent back.
///
/// The driver imports `generated/generated.dart`: if the generated code does
/// not compile, the isolate does not start and this throws. [args] are those of
/// its `main`.
Future<Object?> runGeneratedDriver(
  Map<String, String> files,
  String driver, {
  String folder = 'generated',
  List<String> args = const [],
}) => _runInIsolate(
  {
    for (final MapEntry(:key, :value) in files.entries)
      p.join(folder, key): value,
  },
  driver,
  args,
);

/// [runGeneratedDriver] for a driver given as its [source], such as one whose
/// calls are generated along with the specification.
Future<Object?> runGeneratedSource(Map<String, String> files, String source) =>
    _runInIsolate({
      for (final MapEntry(:key, :value) in files.entries)
        p.join('generated', key): value,
      'main.dart': source,
    });

/// Writes [files], keyed by path relative to a temporary directory, next to
/// the driver [driver], copied as `main.dart` ([files] holds that one when there
/// is no [driver]), runs it and returns the one message it sends back. The
/// directory is deleted when the driver is done.
Future<Object?> _runInIsolate(
  Map<String, String> files, [
  String? driver,
  List<String> args = const [],
]) async {
  final dir = await Directory.systemTemp.createTemp(
    driver == null ? 'driver' : p.basenameWithoutExtension(driver),
  );
  try {
    for (final MapEntry(:key, :value) in files.entries) {
      File(p.join(dir.path, key))
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
    }
    final main = File(p.join(dir.path, 'main.dart'));
    if (driver != null) {
      final drivers = p.join(p.dirname(await fixturePath('')), 'e2e', 'driver');
      File(p.join(drivers, driver)).copySync(main.path);
    }

    final port = ReceivePort();
    final errors = ReceivePort();
    try {
      await Isolate.spawnUri(
        main.uri,
        args,
        port.sendPort,
        // Resolves `package:dio` with this package's configuration.
        packageConfig: await Isolate.packageConfig,
        onError: errors.sendPort,
      );
      return await Future.any([
        port.first,
        errors.first.then((error) => throw StateError('Driver failed: $error')),
      ]);
    } finally {
      port.close();
      errors.close();
    }
  } finally {
    await dir.delete(recursive: true);
  }
}

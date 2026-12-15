import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:dart_openapi_generator/src/builder/open_api_builder.dart';
import 'package:dart_openapi_generator/src/date_time_converter.dart';
import 'package:dart_openapi_generator/src/date_type.dart';
import 'package:dart_openapi_generator/src/generator_config.dart';
import 'package:dart_openapi_generator/src/decimal_type.dart';
import 'package:dart_openapi_generator/src/model_class_modifier.dart';
import 'package:dart_openapi_generator/src/unknown_discriminator.dart';
import 'package:dart_openapi_generator/src/uuid_type.dart';
import 'package:path/path.dart' as p;

/// Absolute path of `test/fixtures/<name>`.
Future<String> fixturePath(String name) async {
  final packageUri = await Isolate.resolvePackageUri(
    Uri.parse('package:dart_openapi_generator/'),
  );
  // packageUri points to lib/ inside the package root
  return p.normalize(
    p.join(packageUri!.toFilePath(), '..', 'test', 'fixtures', name),
  );
}

/// Runs the whole pipeline — the one the builder runs — on the fixture
/// [name]: generated files keyed by path relative to `output_dir`, and the
/// build warnings.
Future<({Map<String, String> files, List<String> warnings})> generateFixture(
  String name, {
  String clientName = 'ApiClient',
  DateTimeConverter dateTimeConverter = DateTimeConverter.iso8601,
  ModelClassModifier modelClassModifier = ModelClassModifier.final$,
  UnknownDiscriminator unknownDiscriminator = UnknownDiscriminator.strict,
  List<String> lenientUnions = const [],
  UuidType uuidType = UuidType.uuidValue,
  DecimalType decimalType = DecimalType.decimal,
  DateType dateType = DateType.dateTime,
}) async => OpenApiBuilder.generateFiles(
  GeneratorConfig(
    inputSpec: await fixturePath(name),
    outputDir: 'lib/generated',
    clientName: clientName,
    dateTimeConverter: dateTimeConverter,
    modelClassModifier: modelClassModifier,
    unknownDiscriminator: unknownDiscriminator,
    lenientUnions: lenientUnions,
    uuidType: uuidType,
    decimalType: decimalType,
    dateType: dateType,
    debugLogging: false,
  ),
);

/// The source of the method [name] in [source]: from its dartdoc to its
/// closing brace.
String methodSource(String source, String name) {
  final lines = source.split('\n');
  final signature = lines.indexWhere(
    (line) => RegExp('^  [^ ].* $name[(<]').hasMatch(line),
  );
  if (signature < 0) throw StateError('Method $name not found');
  var start = signature;
  while (start > 0 && lines[start - 1].startsWith('  ///')) {
    start--;
  }
  final end = lines.indexWhere((line) => line == '  }', signature);
  return lines.sublist(start, end + 1).join('\n');
}

/// Writes the generated [files] next to the driver `test/e2e/driver/<driver>`,
/// runs it in its own isolate and returns what it sent back.
///
/// The driver imports `generated/generated.dart`: if the generated code does
/// not compile, the isolate does not start and this throws.
Future<Map<String, Object?>> runGeneratedDriver(
  Map<String, String> files,
  String driver,
) async {
  final dir = await Directory.systemTemp.createTemp('generated_driver');
  final port = ReceivePort();
  final errors = ReceivePort();
  try {
    for (final MapEntry(:key, :value) in files.entries) {
      File(p.join(dir.path, 'generated', key))
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
    }
    final main = File(
      p.join(p.dirname(await fixturePath('')), 'e2e', 'driver', driver),
    ).copySync(p.join(dir.path, 'main.dart'));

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
    return Map<String, Object?>.from(message as Map);
  } finally {
    port.close();
    errors.close();
    await dir.delete(recursive: true);
  }
}

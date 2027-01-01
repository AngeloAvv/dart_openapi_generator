import 'dart:isolate';

import 'package:dart_openapi_generator/src/builder/open_api_builder.dart';
import 'package:dart_openapi_generator/src/date_time_converter.dart';
import 'package:dart_openapi_generator/src/date_type.dart';
import 'package:dart_openapi_generator/src/generator_config.dart';
import 'package:dart_openapi_generator/src/decimal_type.dart';
import 'package:dart_openapi_generator/src/http_client_type.dart';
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
  HttpClientType httpClient = HttpClientType.dio,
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
    httpClient: httpClient,
    debugLogging: false,
  ),
);

/// The source of the method [name] in [source], from its dartdoc to its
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

/// The source of the private method sending the request of the method [name],
/// which the latter and its `WithResponse` twin share: what is sent is there.
String requestSource(String source, String name) =>
    methodSource(source, '_${name}Request');

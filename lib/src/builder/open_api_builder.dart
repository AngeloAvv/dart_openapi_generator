import 'package:build/build.dart';

import '../decimal_type.dart';
import '../dependency_check.dart';
import '../generator/aggregator_generator.dart';
import '../generator/model_generator.dart';
import '../generator/service_generator.dart';
import '../generator/strong_scalars.dart';
import '../generator_config.dart';
import '../model/schema_object.dart';
import '../model/spec_document.dart';
import '../unknown_discriminator.dart';
import '../uuid_type.dart';
import '../layout/model_layout.dart';
import '../layout/one_of_plan.dart';
import '../name_registry/keyword_escaper.dart';
import '../name_registry/name_converter.dart';
import '../name_registry/name_registry.dart';
import '../name_registry/service_names.dart';
import '../parser/openapi_parser.dart';
import '../parser/spec_sniffer.dart';
import '../parser/version_validator.dart';
import '../spec_loader.dart';
import '../writer/file_writer.dart';

/// Build-time generator that emits model classes, service classes, and the
/// aggregator client for the OpenAPI spec configured in `build.yaml`.
///
/// Unlike a typical [Builder], the entire codegen pipeline (spec read, parse,
/// generate, format) already ran **synchronously in the builder factory**
/// (see `dartOpenApiBuilder` in `lib/builder.dart`) before this instance was
/// constructed — that's what let [buildExtensions] declare the real,
/// project-specific list of output files up front, so build_runner tracks
/// them in its asset graph. [build] itself is purely mechanical: it writes
/// the precomputed [outputFiles] via [BuildStep.writeAsString].
final class OpenApiBuilder implements Builder {
  final GeneratorConfig config;

  /// Precomputed at factory time: relative path (under [config.outputDir])
  /// → final formatted Dart source.
  final Map<String, String> outputFiles;

  /// Warnings collected while [generateFiles] ran in the builder factory
  /// (before a [BuildStep]/`log` zone existed). Flushed to `log.warning` in
  /// [build], which does run inside build_runner's logging zone.
  final List<String> warnings;

  const OpenApiBuilder(this.config, this.outputFiles, this.warnings);

  /// Runs the full codegen pipeline synchronously and returns the finished
  /// `{relativePath: formattedSource}` map plus any advisory warnings raised
  /// along the way. Called once, from the builder factory, before any
  /// [OpenApiBuilder] is constructed.
  static ({Map<String, String> files, List<String> warnings}) generateFiles(
    GeneratorConfig config,
  ) {
    final warnings = <String>[];
    void onWarning(String message) => warnings.add(message);

    final specBytes = readLocalSpec(config.inputSpec);

    final sniffResult = sniffSpec(specBytes);
    final sniffSourceMap = switch (sniffResult) {
      YamlSniffResult(:final sourceMap) => sourceMap,
      JsonSniffResult(:final sourceMap) => sourceMap,
    };
    validateVersion(sniffResult.map['openapi'] as String?, sniffSourceMap);
    checkStrongTypeDependencies(config, sniffResult.map);
    final parseResult = parseSpec(sniffResult.map, sniffSourceMap);

    // Classify every `oneOf` branch once; the registry, the layout and both
    // generators all read that single plan.
    // Dart class names generated outside the models; every schema class must
    // stay clear of them, as all are exported from the same barrel.
    final reservedNames = {
      config.clientName,
      escapeKeyword(config.clientName),
      ...ServiceNames.forDocument(
        parseResult.document,
        escapeKeyword(config.clientName),
      ).classNames,
      // The strong types are imported without a prefix: a schema class of the
      // same name would shadow them.
      if (config.uuidType == UuidType.uuidValue) 'UuidValue',
      if (config.decimalType == DecimalType.decimal) 'Decimal',
    };
    final oneOfPlan = OneOfPlan.build(
      parseResult.document,
      lenientWrappers: lenientUnionNames(parseResult.document, config),
      reservedNames: reservedNames,
    );
    final registry = buildNameRegistry(
      parseResult.document,
      oneOfPlan: oneOfPlan,
      reservedClassNames: reservedNames,
    );
    final layout = ModelLayout.build(
      parseResult.document,
      registry,
      oneOfPlan: oneOfPlan,
    );
    final scalars = StrongScalars(
      uuidType: config.uuidType,
      decimalType: config.decimalType,
      dateType: config.dateType,
    );
    final modelFiles = ModelGenerator(
      registry,
      layout,
      config.dateTimeConverter,
      modelClassModifier: config.modelClassModifier,
      strongScalars: scalars,
      onWarning: onWarning,
    ).generate(parseResult.document);
    final serviceFiles = ServiceGenerator(
      registry,
      layout,
      onWarning: onWarning,
      dateTimeConverter: config.dateTimeConverter,
      clientClassName: escapeKeyword(config.clientName),
      strongScalars: scalars,
    ).generate(parseResult.document);
    final aggregatorFiles = AggregatorGenerator(
      onWarning: onWarning,
      modelClassNames: registry.dartClassNames.toSet(),
    ).generate(parseResult.document, config);

    final allFiles = {...modelFiles, ...serviceFiles, ...aggregatorFiles};
    final files = FileWriter(
      onLog: config.debugLogging ? onWarning : null,
      onWarning: onWarning,
    ).prepare(
      allFiles,
      barrelFileName: '${barrelBaseName(config.outputDir)}.dart',
    );
    return (files: files, warnings: warnings);
  }

  /// Spec names of the unions whose `fromJson` returns an `Unknown<Name>`
  /// variant for an unrecognised discriminator value.
  ///
  /// With `unknown_discriminator: lenient` that is every `oneOf` (or `anyOf`)
  /// with a `discriminator`; otherwise only the ones `lenient_unions` lists. A listed
  /// name that is not such a union fails the build, whatever the global mode:
  /// ignoring it would leave the client strict while its owner believes it is
  /// not.
  static Set<String> lenientUnionNames(
    SpecDocument document,
    GeneratorConfig config,
  ) {
    final eligible = <String>{
      for (final MapEntry(:key, :value) in document.schemas.entries)
        if (value is OneOfSchema && value.discriminatorPropertyName != null)
          key,
    };
    for (final name in config.lenientUnions) {
      if (eligible.contains(name)) continue;
      final known = document.schemas[name];
      final reason = switch (known) {
        null => 'is not a schema of the spec',
        OneOfSchema() => 'is a ${known.keyword} without a discriminator',
        _ => 'is not a oneOf or anyOf with a discriminator',
      };
      throw ArgumentError(
        'dart_openapi_generator: "lenient_unions" lists "$name", which '
        '$reason. '
        'Eligible unions: '
        '${eligible.isEmpty ? '(none)' : (eligible.toList()..sort()).join(', ')}',
      );
    }
    return config.unknownDiscriminator == UnknownDiscriminator.lenient
        ? eligible
        : config.lenientUnions.toSet();
  }

  /// Derives the barrel file's base name (without `.dart`) from `outputDir`'s
  /// last path segment — e.g. `lib/services/network/petstore_client` →
  /// `petstore_client`. Reuses [tagToSnake]'s sanitizer (lowercase, spaces
  /// and hyphens → underscore) since the requirement is identical: turn an
  /// arbitrary human-chosen string into a valid snake_case file name.
  static String barrelBaseName(String outputDir) {
    final normalized =
        outputDir.endsWith('/')
            ? outputDir.substring(0, outputDir.length - 1)
            : outputDir;
    final lastSegment = normalized.split('/').last;
    return tagToSnake(lastSegment);
  }

  // Keyed on the `$package$` synthetic input (not the spec file path):
  // build_runner selects which builder invocations to run for a given input
  // from the STATIC `build_extensions` declared in build.yaml, not from this
  // runtime getter — and that static declaration must also use `$package$`
  // (it can't know the spec path ahead of time). The two must agree, or
  // build_runner runs `build()` against an input this map has no entry for
  // and silently discards every write as "unexpected output".
  @override
  Map<String, List<String>> get buildExtensions => {
    r'$package$': [for (final path in outputFiles.keys) _joinOutputPath(path)],
  };

  @override
  Future<void> build(BuildStep buildStep) async {
    // Warnings were collected synchronously in the builder factory (before a
    // `log` zone existed) — flush them now that we're running inside
    // build_runner's logging zone.
    for (final warning in warnings) {
      log.warning(warning);
    }
    for (final entry in outputFiles.entries) {
      final id = AssetId(buildStep.inputId.package, _joinOutputPath(entry.key));
      await buildStep.writeAsString(id, entry.value);
    }
  }

  String _joinOutputPath(String relativePath) {
    final dir =
        config.outputDir.endsWith('/')
            ? config.outputDir.substring(0, config.outputDir.length - 1)
            : config.outputDir;
    return '$dir/$relativePath';
  }
}

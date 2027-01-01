import 'dart:io';
import 'dart:typed_data';

import 'package:build/build.dart';
import 'package:path/path.dart' as p;

import '../decimal_type.dart';
import '../dependency_check.dart';
import '../generator/aggregator_generator.dart';
import '../generator/model_generator.dart';
import '../generator/runtime_generator.dart';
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
import '../parser/local_documents.dart';
import '../parser/openapi_parser.dart';
import '../parser/source_map.dart';
import '../parser/spec_sniffer.dart';
import '../parser/version_validator.dart';
import '../spec_loader.dart';
import '../writer/file_writer.dart';

typedef GeneratedFiles = ({Map<String, String> files, List<String> warnings});

/// The synchronous factory declares the complete output list up front so
/// downstream builders can import the generated client on the first pass.
/// A watch session reuses this instance across edits to the spec files.
final class OpenApiBuilder implements Builder {
  final GeneratorConfig config;
  late final Set<String> _declared;
  late GeneratedFiles _output;
  var _inputs = <String, Uint8List>{};

  OpenApiBuilder(this.config) {
    _output = _generate(_inputs, const {});
    _declared = _output.files.keys.toSet();
  }

  GeneratedFiles _generate(
    Map<String, Uint8List> inputs,
    Map<String, Uint8List> assets, {
    Set<String>? attempted,
  }) => generateFiles(
    config,
    read: (path) {
      final absolute = p.normalize(p.absolute(path));
      attempted?.add(absolute);
      return inputs[absolute] = assets[absolute] ?? readLocalSpec(path);
    },
  );

  /// Runs the full codegen pipeline synchronously.
  static GeneratedFiles generateFiles(
    GeneratorConfig config, {
    Uint8List Function(String) read = readLocalSpec,
  }) {
    final warnings = <String>[];
    void onWarning(String message) => warnings.add(message);

    final specBytes = read(config.inputSpec);

    final sniffResult = sniffSpec(specBytes);
    final documents = LocalDocuments(config.inputSpec, read);
    final sniffSourceMap = SourceMap.withDocuments(
      sniffResult.sourceMap,
      documents.sourceMapFor,
    );
    validateVersion(sniffResult.map['openapi'] as String?, sniffSourceMap);
    final parseResult = parseSpec(
      sniffResult.map,
      sniffSourceMap,
      documents: documents,
      decimalType: config.decimalType,
    );

    parseResult.document.warnings.forEach(onWarning);

    checkHttpClientDependency(config);
    checkStrongTypeDependencies(config, [
      sniffResult.map,
      ...documents.targets,
    ]);

    // Classify every `oneOf` branch once; the registry, the layout and both
    // generators all read that single plan.
    // Dart class names generated outside the models; every schema class must
    // stay clear of them, as all are exported from the same barrel.
    if (kRuntimeClassNames.contains(escapeKeyword(config.clientName))) {
      throw ArgumentError(
        'dart_openapi_generator: "client_name" is "${config.clientName}", '
        'the name of a generated runtime class. Choose another one.',
      );
    }
    final barrelFileName = '${barrelBaseName(config.outputDir)}.dart';
    final runtime = runtimeFiles(config.httpClient);
    if (runtime.containsKey(barrelFileName)) {
      throw ArgumentError(
        'dart_openapi_generator: the barrel of "output_dir" '
        '"${config.outputDir}" would replace the generated "$barrelFileName". '
        'Choose another directory name.',
      );
    }
    final reservedNames = {
      ...kRuntimeClassNames,
      config.clientName,
      escapeKeyword(config.clientName),
      ...ServiceNames.forDocument(
        parseResult.document,
        escapeKeyword(config.clientName),
      ).classNames,
      // The strong types are imported without a prefix: a schema class of the
      // same name would shadow them.
      'Uint8List',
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
    for (final name in parseResult.document.schemas.keys) {
      if (kRuntimeClassNames.contains(toClassIdentifier(name))) {
        onWarning(
          'Schema "$name" is generated as "${registry.dartClassName(name)}": '
          '"${toClassIdentifier(name)}" is a generated runtime class.',
        );
      }
    }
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
    final aggregator = AggregatorGenerator(
      onWarning: onWarning,
      modelClassNames: registry.dartClassNames.toSet(),
    );
    final serverEnumNames = aggregator.serverEnumNames(
      parseResult.document,
      ServiceNames.forDocument(
        parseResult.document,
        escapeKeyword(config.clientName),
      ),
      config,
    );
    final serviceFiles = ServiceGenerator(
      registry,
      layout,
      onWarning: onWarning,
      dateTimeConverter: config.dateTimeConverter,
      clientClassName: escapeKeyword(config.clientName),
      strongScalars: scalars,
      serverEnumNames: serverEnumNames.values.toSet(),
    ).generate(parseResult.document);
    final aggregatorFiles = aggregator.generate(parseResult.document, config);

    final allFiles = {
      ...runtime,
      ...modelFiles,
      ...serviceFiles,
      ...aggregatorFiles,
    };
    final files = FileWriter(
      onLog: config.debugLogging ? onWarning : null,
      onWarning: onWarning,
    ).prepare(
      allFiles,
      barrelFileName: barrelFileName,
      internal: internalRuntimeFiles,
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
    r'$package$': [for (final path in _declared) _joinOutputPath(path)],
  };

  @override
  Future<void> build(BuildStep buildStep) async {
    await _refresh(buildStep);
    for (final warning in _output.warnings) {
      log.warning(warning);
    }
    for (final entry in _output.files.entries) {
      final id = AssetId(buildStep.inputId.package, _joinOutputPath(entry.key));
      await buildStep.writeAsString(id, entry.value);
    }
  }

  /// BuildStep reads make changes to transitive references invalidate the
  /// build. Reuse the factory output only while every input is unchanged.
  Future<void> _refresh(BuildStep step) async {
    final assets = <String, Uint8List>{};
    var changed = false;
    for (final MapEntry(key: path, value: previous) in _inputs.entries) {
      final id = _asset(step, path);
      if (id != null && await step.canRead(id)) {
        final bytes = await step.readAsBytes(id);
        assets[path] = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
      } else if (File(path).existsSync()) {
        // Absolute paths outside the package and excluded sources are still
        // valid for one-shot builds. A deleted file must not reuse old bytes.
        if (_inputs.length > 1) {
          log.warning(
            'Cannot watch "$path". Include the spec files '
            'in the package target sources in build.yaml.',
          );
        }
        assets[path] = readLocalSpec(path);
      }
      changed |= !_sameBytes(assets[path], previous);
    }
    if (!changed) return;

    final inputs = <String, Uint8List>{};
    final attempted = <String>{};
    final GeneratedFiles output;
    try {
      output = _generate(inputs, assets, attempted: attempted);
    } finally {
      // Creating or repairing a new reference must invalidate a failed build.
      // Keep the last successful input snapshot until generation succeeds.
      for (final path in attempted) {
        if (_inputs.containsKey(path)) continue;
        final id = _asset(step, path);
        if (id != null) await step.canRead(id);
      }
    }
    if (output.files.keys.any((key) => !_declared.contains(key))) {
      throw StateError(
        'The spec now generates new files. Restart '
        'build_runner watch to declare the new outputs.',
      );
    }
    _inputs = inputs;
    _output = output;
  }

  static AssetId? _asset(BuildStep step, String path) {
    if (!p.isWithin(p.current, path)) return null;
    return AssetId(step.inputId.package, p.split(p.relative(path)).join('/'));
  }

  static bool _sameBytes(List<int>? a, List<int> b) {
    if (a == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  String _joinOutputPath(String relativePath) {
    final dir =
        config.outputDir.endsWith('/')
            ? config.outputDir.substring(0, config.outputDir.length - 1)
            : config.outputDir;
    return '$dir/$relativePath';
  }
}

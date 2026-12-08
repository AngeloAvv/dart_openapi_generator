import 'package:build/build.dart';

import 'date_time_converter.dart';
import 'date_type.dart';
import 'model_class_modifier.dart';
import 'unknown_discriminator.dart';

/// Resolved builder configuration, sourced from the `options:` block of the
/// consumer's `build.yaml` (via [BuilderOptions.config]) rather than a Dart
/// annotation — config must be readable synchronously in the builder
/// factory, before any Dart element resolution is possible.
final class GeneratorConfig {
  final String inputSpec;
  final String outputDir;
  final String clientName;
  final DateTimeConverter dateTimeConverter;

  /// Dart type of `format: date`; `date-time` is [dateTimeConverter]'s.
  final DateType dateType;
  final ModelClassModifier modelClassModifier;

  /// Applies to every `oneOf` with a `discriminator`; see [lenientUnions] to
  /// opt in one union at a time.
  final UnknownDiscriminator unknownDiscriminator;

  /// Spec names (keys under `components/schemas`) of the unions that decode an
  /// unrecognised discriminator value into their `Unknown<Name>` variant, even
  /// when [unknownDiscriminator] is [UnknownDiscriminator.strict].
  final List<String> lenientUnions;
  final bool debugLogging;

  const GeneratorConfig({
    required this.inputSpec,
    required this.outputDir,
    required this.clientName,
    required this.dateTimeConverter,
    this.dateType = DateType.dateTime,
    required this.modelClassModifier,
    required this.debugLogging,
    this.unknownDiscriminator = UnknownDiscriminator.strict,
    this.lenientUnions = const [],
  });

  factory GeneratorConfig.fromBuilderOptions(BuilderOptions options) {
    final config = options.config;

    final inputSpec = config['input_spec'];
    if (inputSpec is! String || inputSpec.isEmpty) {
      throw ArgumentError(
        'dart_openapi_generator: "input_spec" must be set to a non-empty '
        'local spec file path in build.yaml, e.g.\n'
        '  targets:\n'
        '    \$default:\n'
        '      builders:\n'
        '        dart_openapi_generator:\n'
        '          options:\n'
        '            input_spec: "openapi/spec.yaml"\n'
        '            output_dir: "lib/generated"',
      );
    }

    final outputDir = config['output_dir'];
    if (outputDir is! String || outputDir.isEmpty) {
      throw ArgumentError(
        'dart_openapi_generator: "output_dir" must be set to a non-empty '
        'path in build.yaml options.',
      );
    }

    return GeneratorConfig(
      inputSpec: inputSpec,
      outputDir: outputDir,
      clientName: (config['client_name'] as String?) ?? 'ApiClient',
      dateTimeConverter: _readDateTimeConverter(config['date_time_converter']),
      dateType: _readDateType(config['date_type']),
      modelClassModifier: _readModelClassModifier(
        config['model_class_modifier'],
      ),
      unknownDiscriminator: _readUnknownDiscriminator(
        config['unknown_discriminator'],
      ),
      lenientUnions: _readLenientUnions(config['lenient_unions']),
      debugLogging: (config['debug_logging'] as bool?) ?? false,
    );
  }

  static DateTimeConverter _readDateTimeConverter(Object? raw) {
    if (raw == null) return DateTimeConverter.iso8601;
    if (raw is! String) {
      throw ArgumentError(
        'dart_openapi_generator: "date_time_converter" must be a string '
        '(one of ${DateTimeConverter.values.map((v) => v.name).join(', ')}), '
        'got: $raw',
      );
    }
    try {
      return DateTimeConverter.values.byName(raw);
    } on ArgumentError {
      throw ArgumentError(
        'dart_openapi_generator: unknown "date_time_converter" value "$raw". '
        'Expected one of: ${DateTimeConverter.values.map((v) => v.name).join(', ')}',
      );
    }
  }

  static const _dateTypeNames = <String, DateType>{
    'date_time': DateType.dateTime,
    'string': DateType.string,
  };

  static DateType _readDateType(Object? raw) {
    if (raw == null) return DateType.dateTime;
    final valid = _dateTypeNames.keys.join(', ');
    if (raw is! String) {
      throw ArgumentError(
        'dart_openapi_generator: "date_type" must be a string '
        '(one of $valid), got: $raw',
      );
    }
    final value = _dateTypeNames[raw];
    if (value == null) {
      throw ArgumentError(
        'dart_openapi_generator: unknown "date_type" value "$raw". '
        'Expected one of: $valid',
      );
    }
    return value;
  }

  static const _modelClassModifierNames = <String, ModelClassModifier>{
    'final': ModelClassModifier.final$,
    'none': ModelClassModifier.none,
  };

  static ModelClassModifier _readModelClassModifier(Object? raw) {
    if (raw == null) return ModelClassModifier.final$;
    final valid = _modelClassModifierNames.keys.join(', ');
    if (raw is! String) {
      throw ArgumentError(
        'dart_openapi_generator: "model_class_modifier" must be a string '
        '(one of $valid), got: $raw',
      );
    }
    final value = _modelClassModifierNames[raw];
    if (value == null) {
      throw ArgumentError(
        'dart_openapi_generator: unknown "model_class_modifier" value "$raw". '
        'Expected one of: $valid',
      );
    }
    return value;
  }

  static const _unknownDiscriminatorNames = <String, UnknownDiscriminator>{
    'strict': UnknownDiscriminator.strict,
    'lenient': UnknownDiscriminator.lenient,
  };

  static UnknownDiscriminator _readUnknownDiscriminator(Object? raw) {
    if (raw == null) return UnknownDiscriminator.strict;
    final valid = _unknownDiscriminatorNames.keys.join(', ');
    if (raw is! String) {
      throw ArgumentError(
        'dart_openapi_generator: "unknown_discriminator" must be a string '
        '(one of $valid), got: $raw',
      );
    }
    final value = _unknownDiscriminatorNames[raw];
    if (value == null) {
      throw ArgumentError(
        'dart_openapi_generator: unknown "unknown_discriminator" value "$raw". '
        'Expected one of: $valid',
      );
    }
    return value;
  }

  static List<String> _readLenientUnions(Object? raw) {
    if (raw == null) return const [];
    if (raw is! List || raw.any((name) => name is! String || name.isEmpty)) {
      throw ArgumentError(
        'dart_openapi_generator: "lenient_unions" must be a list of schema '
        'names, e.g. [Market, Pet], got: $raw',
      );
    }
    return List.unmodifiable(raw.cast<String>());
  }
}

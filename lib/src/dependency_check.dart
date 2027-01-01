import 'dart:convert';
import 'dart:io';

import 'package:yaml/yaml.dart';

import 'decimal_type.dart';
import 'generator_config.dart';
import 'http_client_type.dart';
import 'uuid_type.dart';

/// Fails the build when [spec] uses `format: uuid` or `format: decimal`, the
/// matching option asks for the strong type, and the project does not depend
/// on the package that provides it: the generated code would not compile, and
/// the analyzer error it leaves points at the generated file, not at the fix.
///
/// The packages are looked up in the project's `package_config.json`, read at
/// [packageConfigPath]. Without that file (`dart pub get` never ran) there is
/// nothing to check against, and the check is skipped.
void checkStrongTypeDependencies(
  GeneratorConfig config,
  Object? spec, {
  String packageConfigPath = '.dart_tool/package_config.json',
}) {
  final formats = _formatsIn(spec);
  final needed = <_Requirement>[
    if (config.uuidType == UuidType.uuidValue && formats.contains('uuid'))
      const _Requirement(
        format: 'uuid',
        package: 'uuid',
        constraint: '^4.5.0',
        option: 'uuid_type',
      ),
    if (config.decimalType == DecimalType.decimal &&
        formats.contains('decimal'))
      const _Requirement(
        format: 'decimal',
        package: 'decimal',
        constraint: '^3',
        option: 'decimal_type',
      ),
  ];
  if (needed.isEmpty) return;

  final file = File(packageConfigPath);
  if (!file.existsSync()) return;
  final Set<String> installed;
  try {
    final json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    installed = {
      for (final package in json['packages'] as List<dynamic>)
        (package as Map<String, dynamic>)['name'] as String,
    };
  } on Object {
    // A package config this builder cannot read is not worth failing for.
    return;
  }

  final missing = needed.where((r) => !installed.contains(r.package)).toList();
  if (missing.isEmpty) return;
  throw ArgumentError(
    [
      for (final r in missing)
        'dart_openapi_generator: the spec uses "format: ${r.format}", which is '
            'generated as a `${r.package}` type, but "${r.package}" is not a '
            'dependency of this project. Add `${r.package}: ${r.constraint}` '
            'to your dependencies (then run `dart pub get`), or set '
            '`${r.option}: string` in the builder options of build.yaml.',
    ].join('\n'),
  );
}

/// Fails the build when the project does not depend on the package of the
/// `http_client` option, which the generated code imports.
///
/// The `pubspec.yaml` at [pubspecPath] is read, not the package config: another
/// package often brings `http` along, and a project must not import what it
/// does not declare. Without a pubspec to read the check is skipped.
void checkHttpClientDependency(
  GeneratorConfig config, {
  String pubspecPath = 'pubspec.yaml',
}) {
  final file = File(pubspecPath);
  if (!file.existsSync()) return;
  final Object? pubspec;
  try {
    pubspec = loadYaml(file.readAsStringSync());
  } on Object {
    return;
  }
  if (pubspec is! Map) return;
  final package = config.httpClient.name;
  for (final section in const ['dependencies', 'dev_dependencies']) {
    final packages = pubspec[section];
    if (packages is Map && packages.containsKey(package)) return;
  }
  final (constraint, other) = switch (config.httpClient) {
    HttpClientType.dio => ('^5.5.0', HttpClientType.http),
    HttpClientType.http => ('^1.5.0', HttpClientType.dio),
  };
  throw ArgumentError(
    'dart_openapi_generator: the generated code sends its requests through '
    '"$package", which is not a dependency of this project. Add '
    '`$package: $constraint` to your dependencies (then run `dart pub get`), '
    'or set `http_client: ${other.name}` in the builder options of build.yaml.',
  );
}

final class _Requirement {
  final String format;
  final String package;
  final String constraint;
  final String option;

  const _Requirement({
    required this.format,
    required this.package,
    required this.constraint,
    required this.option,
  });
}

/// Every string `format` declared anywhere in [node].
Set<String> _formatsIn(Object? node) {
  final found = <String>{};
  void visit(Object? value) {
    if (value is Map) {
      final format = value['format'];
      if (format is String) found.add(format);
      value.values.forEach(visit);
    } else if (value is List) {
      value.forEach(visit);
    }
  }

  visit(node);
  return found;
}

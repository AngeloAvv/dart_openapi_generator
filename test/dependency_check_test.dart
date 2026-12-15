import 'dart:convert';
import 'dart:io';

import 'package:dart_openapi_generator/src/decimal_type.dart';
import 'package:dart_openapi_generator/src/dependency_check.dart';
import 'package:dart_openapi_generator/src/generator_config.dart';
import 'package:dart_openapi_generator/src/date_time_converter.dart';
import 'package:dart_openapi_generator/src/model_class_modifier.dart';
import 'package:dart_openapi_generator/src/uuid_type.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

GeneratorConfig _config({
  UuidType uuidType = UuidType.uuidValue,
  DecimalType decimalType = DecimalType.decimal,
}) => GeneratorConfig(
  inputSpec: 'spec.yaml',
  outputDir: 'lib/generated',
  clientName: 'ApiClient',
  dateTimeConverter: DateTimeConverter.iso8601,
  modelClassModifier: ModelClassModifier.final$,
  debugLogging: false,
  uuidType: uuidType,
  decimalType: decimalType,
);

Map<String, Object?> _spec(String format) => {
  'components': {
    'schemas': {
      'A': {
        'properties': {
          'x': {'type': 'string', 'format': format},
        },
      },
    },
  },
};

void main() {
  late Directory dir;

  String packageConfig(List<String> packages) {
    final file = File(p.join(dir.path, 'package_config.json'))
      ..writeAsStringSync(
        jsonEncode({
          'configVersion': 2,
          'packages': [
            for (final name in packages) {'name': name},
          ],
        }),
      );
    return file.path;
  }

  setUp(() => dir = Directory.systemTemp.createTempSync('dependency_check'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('a uuid spec without package:uuid fails with the fix to apply', () {
    final path = packageConfig(['dio']);
    expect(
      () => checkStrongTypeDependencies(
        _config(),
        _spec('uuid'),
        packageConfigPath: path,
      ),
      throwsA(
        isA<ArgumentError>().having(
          (e) => e.message,
          'message',
          allOf(contains('uuid: ^4.5.0'), contains('uuid_type: string')),
        ),
      ),
    );
  });

  test('a decimal spec without package:decimal fails with the fix', () {
    final path = packageConfig(['uuid']);
    expect(
      () => checkStrongTypeDependencies(
        _config(),
        _spec('decimal'),
        packageConfigPath: path,
      ),
      throwsA(
        isA<ArgumentError>().having(
          (e) => e.message,
          'message',
          allOf(contains('decimal: ^3'), contains('decimal_type: string')),
        ),
      ),
    );
  });

  test('a uuid used only by a header parameter needs the package', () {
    final path = packageConfig(['dio']);
    expect(
      () => checkStrongTypeDependencies(_config(), {
        'paths': {
          '/a': {
            'get': {
              'parameters': [
                {
                  'name': 'X-Id',
                  'in': 'header',
                  'schema': {'type': 'string', 'format': 'uuid'},
                },
              ],
            },
          },
        },
      }, packageConfigPath: path),
      throwsA(
        isA<ArgumentError>().having(
          (e) => e.message,
          'message',
          allOf(contains('uuid'), contains('uuid_type: string')),
        ),
      ),
    );
  });

  test('a decimal array header parameter needs the package', () {
    final path = packageConfig(['dio']);
    expect(
      () => checkStrongTypeDependencies(_config(), {
        'paths': {
          '/a': {
            'get': {
              'parameters': [
                {
                  'name': 'X-Amounts',
                  'in': 'header',
                  'schema': {
                    'type': 'array',
                    'items': {'type': 'string', 'format': 'decimal'},
                  },
                },
              ],
            },
          },
        },
      }, packageConfigPath: path),
      throwsA(isA<ArgumentError>()),
    );
  });

  test('a uuid header parameter passes when uuid_type is string', () {
    final path = packageConfig(['dio']);
    checkStrongTypeDependencies(_config(uuidType: UuidType.string), {
      'paths': {
        '/a': {
          'get': {
            'parameters': [
              {
                'name': 'X-Id',
                'in': 'header',
                'schema': {'type': 'string', 'format': 'uuid'},
              },
            ],
          },
        },
      },
    }, packageConfigPath: path);
  });

  test('passes when the packages are there', () {
    final path = packageConfig(['uuid', 'decimal']);
    checkStrongTypeDependencies(_config(), {
      ..._spec('uuid'),
      'x': _spec('decimal'),
    }, packageConfigPath: path);
  });

  test('passes without the packages when the option is string', () {
    final path = packageConfig([]);
    checkStrongTypeDependencies(
      _config(uuidType: UuidType.string, decimalType: DecimalType.string),
      {..._spec('uuid'), 'x': _spec('decimal')},
      packageConfigPath: path,
    );
  });

  test('passes when the spec does not use the format', () {
    final path = packageConfig([]);
    checkStrongTypeDependencies(
      _config(),
      _spec('date-time'),
      packageConfigPath: path,
    );
  });

  test('is skipped when there is no package config', () {
    checkStrongTypeDependencies(
      _config(),
      _spec('uuid'),
      packageConfigPath: p.join(dir.path, 'missing.json'),
    );
  });
}

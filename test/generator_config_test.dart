import 'package:build/build.dart';
import 'package:dart_openapi_generator/src/date_time_converter.dart';
import 'package:dart_openapi_generator/src/date_type.dart';
import 'package:dart_openapi_generator/src/decimal_type.dart';
import 'package:dart_openapi_generator/src/generator_config.dart';
import 'package:dart_openapi_generator/src/http_client_type.dart';
import 'package:dart_openapi_generator/src/model_class_modifier.dart';
import 'package:dart_openapi_generator/src/unknown_discriminator.dart';
import 'package:dart_openapi_generator/src/uuid_type.dart';
import 'package:test/test.dart';

GeneratorConfig _fromConfig(Map<String, dynamic> config) =>
    GeneratorConfig.fromBuilderOptions(BuilderOptions(config));

void main() {
  _strongTypeOptions();
  test('http_client selects the client, dio unless set', () {
    const base = {'input_spec': 'a.yaml', 'output_dir': 'lib/generated'};
    expect(_fromConfig(base).httpClient, HttpClientType.dio);
    for (final client in HttpClientType.values) {
      expect(
        _fromConfig({...base, 'http_client': client.name}).httpClient,
        client,
      );
    }
    expect(
      () => _fromConfig({...base, 'http_client': 'chopper'}),
      throwsA(
        isA<ArgumentError>().having(
          (e) => e.message,
          'message',
          allOf(contains('http_client'), contains('dio, http')),
        ),
      ),
    );
  });

  group('required fields', () {
    test('missing input_spec throws ArgumentError', () {
      expect(
        () => _fromConfig({'output_dir': 'lib/generated'}),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            contains('input_spec'),
          ),
        ),
      );
    });

    test('empty input_spec throws ArgumentError', () {
      expect(
        () => _fromConfig({'input_spec': '', 'output_dir': 'lib/generated'}),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('missing output_dir throws ArgumentError', () {
      expect(
        () => _fromConfig({'input_spec': 'openapi.yaml'}),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            contains('output_dir'),
          ),
        ),
      );
    });
  });

  group('defaults', () {
    test('clientName defaults to ApiClient', () {
      final config = _fromConfig({
        'input_spec': 'openapi.yaml',
        'output_dir': 'lib/generated',
      });
      expect(config.clientName, equals('ApiClient'));
    });

    test('dateTimeConverter defaults to iso8601', () {
      final config = _fromConfig({
        'input_spec': 'openapi.yaml',
        'output_dir': 'lib/generated',
      });
      expect(config.dateTimeConverter, equals(DateTimeConverter.iso8601));
    });

    test('debugLogging defaults to false', () {
      final config = _fromConfig({
        'input_spec': 'openapi.yaml',
        'output_dir': 'lib/generated',
      });
      expect(config.debugLogging, isFalse);
    });
  });

  group('date_time_converter parsing', () {
    test('"timestamp" resolves to DateTimeConverter.timestamp', () {
      final config = _fromConfig({
        'input_spec': 'openapi.yaml',
        'output_dir': 'lib/generated',
        'date_time_converter': 'timestamp',
      });
      expect(config.dateTimeConverter, equals(DateTimeConverter.timestamp));
    });

    test('unknown value throws ArgumentError', () {
      expect(
        () => _fromConfig({
          'input_spec': 'openapi.yaml',
          'output_dir': 'lib/generated',
          'date_time_converter': 'not_a_real_value',
        }),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('model_class_modifier parsing', () {
    test(r'defaults to ModelClassModifier.final$ when absent', () {
      final config = _fromConfig({
        'input_spec': 'openapi.yaml',
        'output_dir': 'lib/generated',
      });
      expect(config.modelClassModifier, equals(ModelClassModifier.final$));
    });

    test(r'"final" resolves to ModelClassModifier.final$', () {
      final config = _fromConfig({
        'input_spec': 'openapi.yaml',
        'output_dir': 'lib/generated',
        'model_class_modifier': 'final',
      });
      expect(config.modelClassModifier, equals(ModelClassModifier.final$));
    });

    test('"none" resolves to ModelClassModifier.none', () {
      final config = _fromConfig({
        'input_spec': 'openapi.yaml',
        'output_dir': 'lib/generated',
        'model_class_modifier': 'none',
      });
      expect(config.modelClassModifier, equals(ModelClassModifier.none));
    });

    test(r'"final$" is rejected — the $ is a Dart artifact, not config', () {
      expect(
        () => _fromConfig({
          'input_spec': 'openapi.yaml',
          'output_dir': 'lib/generated',
          'model_class_modifier': r'final$',
        }),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('unknown value throws ArgumentError listing the valid ones', () {
      expect(
        () => _fromConfig({
          'input_spec': 'openapi.yaml',
          'output_dir': 'lib/generated',
          'model_class_modifier': 'interface',
        }),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            allOf(contains('final'), contains('none')),
          ),
        ),
      );
    });

    test('non-string value throws ArgumentError', () {
      expect(
        () => _fromConfig({
          'input_spec': 'openapi.yaml',
          'output_dir': 'lib/generated',
          'model_class_modifier': true,
        }),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('unknown_discriminator parsing', () {
    const base = {'input_spec': 'openapi.yaml', 'output_dir': 'lib/generated'};

    test('defaults to strict, with no lenient union', () {
      final config = _fromConfig(base);

      expect(config.unknownDiscriminator, UnknownDiscriminator.strict);
      expect(config.lenientUnions, isEmpty);
    });

    test('"lenient" and "strict" resolve to their values', () {
      expect(
        _fromConfig({
          ...base,
          'unknown_discriminator': 'lenient',
        }).unknownDiscriminator,
        UnknownDiscriminator.lenient,
      );
      expect(
        _fromConfig({
          ...base,
          'unknown_discriminator': 'strict',
        }).unknownDiscriminator,
        UnknownDiscriminator.strict,
      );
    });

    test('an invalid value fails and lists the allowed ones', () {
      expect(
        () => _fromConfig({...base, 'unknown_discriminator': 'lax'}),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('"lax"'),
              contains('unknown_discriminator'),
              contains('strict, lenient'),
            ),
          ),
        ),
      );
    });

    test('a value that is not a string fails and lists the allowed ones', () {
      expect(
        () => _fromConfig({...base, 'unknown_discriminator': true}),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            contains('strict, lenient'),
          ),
        ),
      );
    });

    test('lenient_unions is read as a list of names', () {
      final config = _fromConfig({
        ...base,
        'lenient_unions': ['Market', 'Pet'],
      });

      expect(config.lenientUnions, ['Market', 'Pet']);
    });

    test('lenient_unions that is not a list of names fails', () {
      for (final bad in <Object>[
        'Market',
        3,
        [1],
        [''],
      ]) {
        expect(
          () => _fromConfig({...base, 'lenient_unions': bad}),
          throwsA(
            isA<ArgumentError>().having(
              (e) => e.message,
              'message',
              contains('lenient_unions'),
            ),
          ),
          reason: '$bad',
        );
      }
    });
  });

  group('explicit overrides', () {
    test('all fields are read from config when provided', () {
      final config = _fromConfig({
        'input_spec': 'openapi.yaml',
        'output_dir': 'lib/generated',
        'client_name': 'PetClient',
        'date_time_converter': 'timestamp',
        'model_class_modifier': 'none',
        'debug_logging': true,
      });
      expect(config.inputSpec, equals('openapi.yaml'));
      expect(config.outputDir, equals('lib/generated'));
      expect(config.clientName, equals('PetClient'));
      expect(config.dateTimeConverter, equals(DateTimeConverter.timestamp));
      expect(config.modelClassModifier, equals(ModelClassModifier.none));
      expect(config.debugLogging, isTrue);
    });
  });
}

void _strongTypeOptions() {
  const base = {'input_spec': 'openapi.yaml', 'output_dir': 'lib/generated'};

  group('uuid_type / decimal_type / date_type parsing', () {
    test('default to the strong types', () {
      final config = _fromConfig(base);
      expect(config.uuidType, UuidType.uuidValue);
      expect(config.decimalType, DecimalType.decimal);
      expect(config.dateType, DateType.dateTime);
    });

    test('accept string', () {
      final config = _fromConfig({
        ...base,
        'uuid_type': 'string',
        'decimal_type': 'string',
        'date_type': 'string',
      });
      expect(config.uuidType, UuidType.string);
      expect(config.decimalType, DecimalType.string);
      expect(config.dateType, DateType.string);
    });

    test('accept the strong names explicitly', () {
      final config = _fromConfig({
        ...base,
        'uuid_type': 'uuid_value',
        'decimal_type': 'decimal',
        'date_type': 'date_time',
      });
      expect(config.uuidType, UuidType.uuidValue);
      expect(config.decimalType, DecimalType.decimal);
      expect(config.dateType, DateType.dateTime);
    });

    test('reject unknown values naming the option', () {
      expect(
        () => _fromConfig({...base, 'uuid_type': 'guid'}),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            allOf(contains('uuid_type'), contains('uuid_value, string')),
          ),
        ),
      );
      expect(
        () => _fromConfig({...base, 'decimal_type': 3}),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            contains('decimal_type'),
          ),
        ),
      );
      expect(
        () => _fromConfig({...base, 'date_type': 'local'}),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            allOf(contains('date_type'), contains('date_time, string')),
          ),
        ),
      );
    });
  });
}

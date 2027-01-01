import 'package:dart_openapi_generator/src/unknown_discriminator.dart';
import 'package:test/test.dart';

import '../support/e2e.dart';

/// Runs the code generated from `lenient_union.yaml`, in lenient mode, against
/// a canned Dio adapter (see `driver/lenient_driver.dart`): a payload carrying
/// a discriminator value the client does not know decodes into `UnknownMarket`
/// instead of failing the whole response.
void main() {
  late Map<String, Object?> found;

  setUpAll(() async {
    final message = await runDriver('lenient_driver.dart', const [
      DriverFixture(
        'lenient_union.yaml',
        'generated',
        unknownDiscriminator: UnknownDiscriminator.lenient,
      ),
    ]);
    found = Map<String, Object?>.from(message as Map);
  });

  test('a list of unions decodes the known elements and keeps the unknown', () {
    expect(found['markets'], ['football:2', 'unknown:basketball', 'tennis:5']);
  });

  test('a single union property decodes like a list element', () {
    expect(found['main'], 'tennis:3');
  });

  test(
    'inline and named maps decode union values and round-trip their keys',
    () {
      final decoded = {
        'home': 'football:2',
        'additionalProperties': 'unknown:basketball',
      };
      final wire = {
        'home': {
          'kind': 'football',
          'goals': 2,
          'extension': 7,
          'details': [
            {'label': 'tag', 'extension': 42},
          ],
        },
        'additionalProperties': found['unknownJson'],
      };
      expect(found['inlineMap'], decoded);
      expect(found['registry'], decoded);
      expect((found['roundTrip'] as Map)['byName'], wire);
      expect(found['registryJson'], wire);
      expect(found['constructedRows'], [wire]);
      expect((found['roundTrip'] as Map)['recursiveRows'], [
        {
          'child': [[]],
        },
      ]);
      expect(found['absentInlineMap'], isNull);
    },
  );

  test(
    'a recursive map preserves its child’s declared property and extras',
    () {
      expect(found['emptyExtras'], isEmpty);
      expect(found['childDeclared'], 'declared');
      expect(found['childExtras'], {'extra': 'kept'});
      expect((found['roundTrip'] as Map)['children'], {
        'missing': null,
        'child': {
          'markets': [],
          'additionalProperties': 'declared',
          'extra': 'kept',
        },
      });
    },
  );

  test('a typed map preserves implicit extras in its array items', () {
    expect((found['roundTrip'] as Map)['cats'], {
      'tabby': [
        {'species': 'cat', 'extension': 7},
      ],
    });
  });

  test('a scalar map item model can still be constructed as const', () {
    expect(found['constCatExtras'], isEmpty);
  });

  test('unformatted map numbers keep large integers and fractions', () {
    final measurements = (found['roundTrip'] as Map)['measurements'] as Map;
    expect(measurements['large'], isA<int>());
    expect(measurements, {
      'large': 9007199254740993,
      'fraction': 1.5,
      'empty': null,
    });
  });

  test('numeric map shapes preserve exact wire values', () {
    final json = found['roundTrip'] as Map;
    expect(json['numberLists'], {
      'a': [9007199254740993, 1.5, null],
    });
    expect(json['numberRegistries'], {
      'first': {'large': 9007199254740993},
    });
    expect(json['namedNumberEnums'], {'a': 9007199254740993, 'b': 1.5});
    expect(json['numberEnums'], {
      'a': [9007199254740993, 1.5, null],
    });
    expect(json['customNumbers'], {'a': 9007199254740993});
    expect((json['integerEnums'] as Map)['a'], isA<int>());
    expect(json['decimalRegistries'], {
      'first': {'large': 9007199254740993},
    });
    expect(found['sameCatHash'], isTrue);
    final integers = json['integerRegistries'] as Map;
    expect(
      (integers['first'] as Map)['a'],
      isA<int>().having((v) => v, 'value', 1),
    );
    expect(json['aliasNumbers'], {'a': 9007199254740993});
    expect(json['decimalNumbers'], {'a': 9007199254740993, 'b': 1.5});
    expect(
      (json['integerNumbers'] as Map)['a'],
      isA<int>().having((v) => v, 'value', 1),
    );
  });

  test('UnknownMarket keeps the payload as received', () {
    expect(found['unknownJson'], {
      'kind': 'basketball',
      'points': 102,
      'quarters': [
        {'n': 1, 'score': 24},
        {'n': 2, 'score': 30},
      ],
    });
  });

  test('toJson round-trips the unknown element untouched', () {
    final json = found['roundTrip'] as Map;
    expect(json['markets'], [
      {'goals': 2, 'kind': 'football'},
      {
        'kind': 'basketball',
        'points': 102,
        'quarters': [
          {'n': 1, 'score': 24},
          {'n': 2, 'score': 30},
        ],
      },
      {'kind': 'tennis', 'sets': 5},
    ]);
  });

  test('equality and hashCode compare the payload deeply', () {
    expect(found['equalToCopy'], isTrue);
    expect(found['sameHash'], isTrue);
    expect(found['notEqualToOther'], isFalse);
  });

  test('a missing or null discriminator is still rejected', () {
    expect(found['missingDiscriminator'], 'decoding ArgumentError');
    expect(found['nullDiscriminator'], 'decoding ArgumentError');
  });
}

import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// Compiles the code generated from `any_of.yaml` and decodes payloads with
/// it (see `driver/any_of_driver.dart`).
void main() {
  late Map<String, Object?> results;

  setUpAll(() async {
    final message = await runDriver('any_of_driver.dart', const [
      DriverFixture('any_of.yaml', 'any_of', lenientUnions: ['Animal']),
    ]);
    results = Map<String, Object?>.from(message as Map);
  });

  test('anyOf [\$ref, null] decodes to a nullable reference', () {
    expect(results['nullDevice'], isTrue);
    expect(results['device'], 'abc');
  });

  test('anyOf [T, null] decodes to a nullable primitive', () {
    expect(results['nullNote'], isTrue);
    expect(results['note'], 'after breakfast');
  });

  test('an inline multi-branch anyOf property keeps the raw value', () {
    expect(results['nullKind'], isTrue);
    expect(results['kind'], 'weight');
  });

  test('nullable anyOf fields round-trip through toJson', () {
    expect(results['roundTrip'], {
      'id': 2,
      'kind': 'weight',
      'device': {'serial': 'abc'},
      'note': 'after breakfast',
    });
  });

  test('an anyOf response body picks the variant that decodes', () {
    expect(results['readings'], 'readings:1');
    expect(results['summaries'], 'summaries:4,5');
    expect(results['summariesToJson'], [
      {'count': 6},
    ]);
  });

  test('anyOf [\$ref, null] array items decode to nullable items', () {
    expect(results['slots'], ['x', null]);
    expect(results['labels'], ['kitchen', null]);
  });

  test('anyOf [\$ref, null] map values decode to nullable values', () {
    expect(results['rooms'], {'hall': 'h', 'attic': null});
  });

  test('an allOf member anyOf [\$ref, null] is merged like the \$ref', () {
    expect(results['badge'], {'serial': 'b1', 'level': 2});
  });

  test('an allOf member anyOf union is reported and skipped', () async {
    final generated = await generateFixture('any_of.yaml');
    expect(
      generated.warnings,
      contains(allOf(contains('PetBadge'), contains('an anyOf'))),
    );
    expect(results['petBadge'], {'level': 3});
  });

  test('nullable date-time map values round-trip through toJson', () {
    expect(results['stampsToJson'], {
      'start': '2026-01-02T03:04:05.000Z',
      'end': null,
    });
  });

  test('a named anyOf [\$ref, null] component is a nullable reference', () {
    expect(results['backup'], isNull);
    expect(results['primary'], isTrue);
  });

  test('nullable items and values round-trip through toJson', () {
    expect(results['matrix'], 2026);
    expect(results['updated'], 'null');
    expect(results['pairingToJson'], {
      'backup': null,
      'matrix': [
        ['2026-01-02T03:04:05.000Z', null],
        null,
      ],
      'labels': ['kitchen', null],
      'slots': [
        {'serial': 'x'},
        null,
      ],
    });
    expect(results['roomsToJson'], {
      'home': 'A',
      'hall': {'serial': 'h'},
      'attic': null,
    });
  });

  test('an anyOf [\$ref, null] response body may be null', () {
    expect(results['found'], 1);
    expect(results['deleted'], isTrue);
  });

  test('an array response of anyOf [\$ref, null] items keeps null items', () {
    expect(results['devices'], ['a', null]);
  });

  test('int | float decodes to num, keeping ints and doubles apart', () {
    final ints = results['measurementInts'] as Map;
    expect(ints['value'], '1:int');
    expect(ints['samples'], ['2:int', '2.5:double']);
    expect(ints['typeArray'], '3');
    expect(ints['score'], '4');
    final doubles = results['measurementDoubles'] as Map;
    expect(doubles['value'], '1.5:double');
    expect(doubles['typeArray'], '3.5');
    expect(doubles['score'], '4.5');
    final nulls = results['measurementNulls'] as Map;
    expect(nulls['value'], 'null:Null');
    expect(nulls['score'], 'null');
  });

  test('int | float round-trips through toJson unchanged', () {
    expect((results['measurementInts'] as Map)['toJson'], {
      'value': 1,
      'samples': [2, 2.5],
      'typeArray': 3,
      'score': 4,
      'source': 5,
      'owner': 'me',
      'holder': 'me',
      'tag': 'red',
      'tagCopy': {'serial': 't'},
      'tags': ['blue', null],
      'scoreCopy': 2,
      'scores': [1, 1.5],
      'oneOfNum': 3,
    });
  });

  test(
    'a property of a union with a non-object branch decodes every branch',
    () {
      expect((results['measurementInts'] as Map)['source'], 'int:5');
      expect((results['measurementDoubles'] as Map)['source'], 'device:d');
      expect((results['measurementNulls'] as Map)['source'], 'null');
    },
  );

  test('a lenient anyOf with a discriminator decodes an unknown value', () {
    expect(results['animals'], ['cat:9', 'dog:true', 'unknown:fish']);
  });

  test('a branch that accepts null makes the union nullable', () {
    expect((results['measurementInts'] as Map)['owner'], 'me');
    expect((results['measurementDoubles'] as Map)['owner'], 'device:o');
    expect((results['measurementNulls'] as Map)['owner'], 'null');
    expect((results['measurementInts'] as Map)['holder'], 'string:me');
    expect((results['measurementDoubles'] as Map)['holder'], 'device:o');
    expect((results['measurementNulls'] as Map)['holder'], 'null');
  });

  test('inline nullable response bodies may be null', () {
    expect(results['latest'], isTrue);
    expect(results['todayNote'], 'hi');
    expect(results['spare'], isTrue);
  });

  test('a nullable or allOf-wrapped union with a string branch decodes it', () {
    final ints = results['measurementInts'] as Map;
    expect(ints['tag'], 'string:red');
    expect(ints['tagCopy'], 'device:t');
    expect(ints['tags'], ['string:blue', 'null']);
    final doubles = results['measurementDoubles'] as Map;
    expect(doubles['tag'], 'device:t');
    expect(doubles['tagCopy'], 'string:green');
    expect((results['measurementNulls'] as Map)['tag'], 'null');
  });

  test('an allOf-wrapped num typedef decodes and encodes as a number', () {
    final ints = results['measurementInts'] as Map;
    expect(ints['scoreCopy'], '2');
    expect(ints['scores'], '[1, 1.5]');
    expect((results['measurementDoubles'] as Map)['scoreCopy'], '2.5');
  });

  test('oneOf [integer, number, null] is a num?', () {
    expect((results['measurementInts'] as Map)['oneOfNum'], '3');
    expect((results['measurementDoubles'] as Map)['oneOfNum'], '3.5');
    expect((results['measurementNulls'] as Map)['oneOfNum'], 'null');
  });

  test('scalar bodies are decoded and sent as scalars', () {
    expect(results['latestText'], isTrue);
    expect(results['top'], '7');
    expect(results['postedScore'], '2.5');
    expect(results['labelList'], ['a', null]);
  });

  test('scalar bodies are sent as JSON with a JSON content type', () {
    expect(results['sentBodies'], {
      'POST /scores/top': ['application/json', '2.5'],
      'POST /notes/text': ['application/json', r'"say \"hi\""'],
      'POST /counts/maybe': ['application/json', 'null'],
      'POST /labels/bulk': ['application/json', '["a",null]'],
      'POST /flags': ['application/json', 'true'],
    });
  });

  test('an alias of an alias of a primitive is that primitive', () {
    expect(results['currentName'], 'ada');
    expect(results['names'], [
      'ada',
      ['bob'],
      {
        'current': 'ada',
        'past': ['bob'],
      },
    ]);
  });
}

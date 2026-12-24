import 'package:dart_openapi_generator/src/date_time_converter.dart';
import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// Compiles and runs the code generated from `ref_defaults.json` (see
/// `driver/ref_defaults_driver.dart`): each `default` next to a `$ref` is
/// either applied, as the decoder reads it, or left out with a warning. None
/// makes `fromJson` fail.
void main() {
  const instant = '2020-01-01T00:00:00.000Z';

  /// What a missing key becomes with either converter.
  const applied = <String, Object>{
    'count': 1,
    'counts': [1, 2],
    'color': 'red',
    'day': '2020-02-03T00:00:00.000Z',
    'money': '1.5',
    'instant': instant,
    'slot': ['Slot', instant],
    'tagged': ['Tagged', 'k', null],
    'inner': ['InnerWhen', instant],
    // A nested union takes the values the variants of its own do not.
    'outer': ['InnerWhen', instant],
    'outerCount': ['OuterInt', 5],
    'countOrWhen': ['CountOrWhenWhen', instant],
    'countsOrWhensCount': [
      ['CountOrWhenInt', 5],
    ],
    // The variant the decoder picks, not the first that declares `at`.
    'shape': ['Slot', instant],
    'shapeTagged': ['Tagged', 'k', instant],
    'pet': ['Tagged', 'tagged', instant],
    // `Recursive` is tried after `Safe`, so it is never reached.
    'safeFirst': 'Safe',
    // Only the defaults of the loop itself are left out.
    'ping': ['Ping', null],
    'pong': ['Pong', 3, null],
    'broken': ['Broken', null],
    'tree.label': 'x',
    'tree.tag': <String, Object?>{},
    'upload.note': 'red',
  };

  /// Values the decoder would reject.
  const rejected = {
    'countText',
    'countFraction',
    'countsNull',
    'countsText',
    'countsObject',
    'colorUnknown',
    'dayText',
    'moneyText',
    'whenText',
    'slotText',
    'slotList',
    'taggedIncomplete',
    'rowsText',
    'shapeText',
    'petUnknown',
    'petUntagged',
    // The union tries itself first, without end.
    'selfish',
    'upload.file',
  };

  Future<(Map<Object?, Object?>, List<String>)> run(
    DateTimeConverter converter,
  ) async {
    final generated = await generateFixture(
      'ref_defaults.json',
      dateTimeConverter: converter,
    );
    final results = await runGeneratedDriver(
      generated.files,
      'ref_defaults_driver.dart',
    );
    return (results as Map, generated.warnings);
  }

  test('iso8601 date-times', () async {
    final (results, warnings) = await run(DateTimeConverter.iso8601);
    expect(results, {
      ...applied,
      for (final name in rejected) name: null,
      // Items that are inline objects stay as received.
      'rows': [
        {'at': '2020-01-01T00:00:00Z'},
      ],
      'countsOrWhens': [
        ['CountOrWhenWhen', instant],
      ],
    });
    expect(
      warnings.where((w) => w.startsWith('The default of ')),
      hasLength(
        rejected.length + ['Ping.pong', 'Pong.ping', 'Broken.again'].length,
      ),
    );
  });

  test('timestamp date-times', () async {
    final (results, warnings) = await run(DateTimeConverter.timestamp);
    expect(results, {
      ...applied,
      for (final name in rejected) name: null,
      'rows': [
        {'at': DateTime.utc(2020).millisecondsSinceEpoch},
      ],
      // The integer variant would take the timestamp.
      'countsOrWhens': null,
    });
    expect(
      warnings,
      contains(startsWith('The default of "Holder.countsOrWhens" is not')),
    );
  });
}

import 'package:dart_openapi_generator/src/date_time_converter.dart';
import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// Compiles and runs the code generated from `issue_38.json` (see
/// `driver/ref_siblings_driver.dart`): keywords next to a `$ref`.
void main() {
  late Map<String, Object?> results;

  setUpAll(() async {
    final generated = await generateFixture('issue_38.json');
    final message = await runGeneratedDriver(
      generated.files,
      'ref_siblings_driver.dart',
    );
    results = Map<String, Object?>.from(message as Map);
  });

  test('optional filters only conflict when both send the same key', () {
    expect(results['queries'], [
      {'id': '1'},
      {'id': '2'},
      {'id': '3'},
    ]);
    expect(results['conflict'], contains('id'));
  });

  test('nullable references decode null', () {
    expect(results['owner'], isNull);
    expect(results['members'], [null]);
    expect(results['byRole'], {'admin': null});
  });

  test('a default applies only to a missing key', () {
    expect(results['default backup'], {'id': 42});
    expect(results['null backup'], isNull);
  });

  group('nullable next to the \$ref of a parameter', () {
    late Map<String, Object?> requests;

    setUpAll(() async {
      final generated = await generateFixture('issue_38_parameters.json');
      final message = await runGeneratedDriver(
        generated.files,
        'ref_parameters_driver.dart',
      );
      requests = Map<String, Object?>.from(message as Map);
    });

    Map<Object?, Object?> request(String name) => requests[name] as Map;

    test('a null value is left out of the query and the headers', () {
      final url = Uri.parse(request('empty')['url'] as String);
      expect(url.path, '/items/1');
      expect(url.queryParameters, {'colors': 'red', 'plain': 'red'});
      expect(request('empty')['headers'], isEmpty);
    });

    test('a value is sent as it is without nullable', () {
      final url = Uri.parse(request('full')['url'] as String);
      expect(url.queryParameters, {
        'color': 'green',
        'when': '2020-01-01T00:00:00.000Z',
        'day': '2020-03-09',
        'money': '1.5',
        'ids': '2',
        'a': 'f',
        'deep[a]': 'd',
        'colors': 'red',
        'raw': 'a/b',
        'json': '{"a":"j"}',
        'price': '2.5',
        'maybe': 'red',
        'plain': 'red',
      });
      expect(url.queryParametersAll['ids'], ['1', '2']);
      expect(request('full')['headers'], {
        'X-Color': 'green',
        'X-Text': 't',
        'X-When': '2020-01-01T00:00:00.000Z',
        'X-Ids': '3,4',
        'X-Maybe': 'm',
      });
    });
  });

  test('a timestamp default next to a \$ref is read as ISO 8601', () async {
    final generated = await generateFixture(
      'issue_38_timestamp.json',
      dateTimeConverter: DateTimeConverter.timestamp,
    );
    final message = await runGeneratedDriver(
      generated.files,
      'ref_timestamp_driver.dart',
    );
    expect(message, {
      'history': 2,
      'named': 3,
      'slot': 4,
      'counted': 'CountOrWhenWhen',
      'counts': null,
      'sentCounts': [5],
      'node': null,
      'leafNext': true,
      'chain': null,
      'pong': true,
      'shape': DateTime.utc(2020, 1, 16).millisecondsSinceEpoch,
      'arrays': [DateTime.utc(2020, 1, 17).millisecondsSinceEpoch],
      'whensFirst': [DateTime.utc(2020, 1, 13).millisecondsSinceEpoch],
      'flags': [DateTime.utc(2020, 1, 14).millisecondsSinceEpoch],
      'never': DateTime.utc(2020, 1, 15).millisecondsSinceEpoch,
      'fallback': containsPair('kind', 'Timed'),
      'countedAt': DateTime.utc(2020, 1, 9).millisecondsSinceEpoch,
      'sentCount': 5,
      'tagged': {
        'kind': 'timed',
        'at': DateTime.utc(2020, 1, 10).millisecondsSinceEpoch,
      },
      'aliased': 5,
      'aliasedList': 6,
      'either': DateTime.utc(2020, 1, 7).millisecondsSinceEpoch,
      'labelled': '2020-01-08T00:00:00Z',
      'missing': '2020-01-01T00:00:00.000Z',
      'null': null,
      'sent': '1970-01-01T00:00:00.000Z',
    });
  });
}

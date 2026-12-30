import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

void main() {
  test('Dio sends converted map values and JSON arrays of models', () async {
    final generated = await generateFixture('request_collections.yaml');
    const day = '2026-01-02T00:00:00.000Z';
    const owner = '6ba7b810-9dad-11d1-80b4-00c04fd430c8';
    expect(
      await runGeneratedDriver(
        generated.files,
        'request_collections_driver.dart',
      ),
      [
        {
          'from': day,
          'x': 'dark-red',
          'filter': '{"from":"$day"}',
          'window':
              '{"at":"$day","since":"$day",'
              '"inner":{"at":"$day","label":"x","since":"$day"}}',
          'box[at]': day,
          'raw[at]': day,
          'choices': '{"c":"dark-red","raw":"blue"}',
          'nested': '{"days":[{"from":"$day"}]}',
        },
        'from,$day',
        'application/json',
        [
          {'from': day},
        ],
        'application/json',
        [
          {'name': 'x'},
        ],
        {
          'totals': '{"amount":"1.25","day":"$day","other":2.5}',
          'owner': owner,
          'fee': '0.25',
        },
        null,
        'application/json',
        [
          {'amount': '1.25', 'day': day, 'other': 2.5},
        ],
        'application/json',
        [
          {'owner': owner, 'fee': '0.25'},
        ],
        'application/json',
        [
          {'from': day},
        ],
      ],
    );
  });

  test('a service imports exactly the strong types its code names', () async {
    final generated = await generateFixture('request_collections.yaml');
    final ledgers = generated.files['services/ledgers_api.dart']!;
    expect(ledgers, contains('package:decimal/decimal.dart'));
    // The items with a Uuid are models: their service never handles one itself,
    // nor does the one of a map body handle a Decimal.
    expect(ledgers, isNot(contains('package:uuid/uuid_value.dart')));
    final rates = generated.files['services/rates_api.dart']!;
    expect(rates, contains('SetRatesRequest body'));
    expect(rates, isNot(contains('package:decimal/decimal.dart')));
  });
}

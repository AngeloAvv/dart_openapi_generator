import 'dart:convert';

import 'package:test/test.dart';

import '../support/e2e.dart';

/// Compiles and runs the code generated from `uuid_decimal.yaml` (see
/// `driver/uuid_decimal_driver.dart`): `format: uuid` and `format: decimal`
/// are `UuidValue` and `Decimal` in the models and the parameters, and still
/// travel as their JSON wire form.
void main() {
  late Map<String, Object?> results;

  setUpAll(() async {
    final message = await runDriver('uuid_decimal_driver.dart', const [
      DriverFixture('uuid_decimal.yaml', 'generated'),
    ]);
    results = Map<String, Object?>.from(message as Map);
  });

  test('only plain numeric unions collapse to num', () {
    final values = results['amounts'] as List;
    expect(values.take(3), [true, 2, 3]);
    expect(jsonDecode(values.last as String), {
      'amount': 1.25,
      'tax': 2,
      'plain': 3,
    });
  });

  test('uuid fields decode into UuidValue', () {
    expect(results['id'], '6ba7b810-9dad-11d1-80b4-00c04fd430c8');
    expect(results['owner'], '6ba7b811-9dad-11d1-80b4-00c04fd430c8');
    expect(results['lineIds'], [
      '6ba7b810-9dad-11d1-80b4-00c04fd430c8',
      '6ba7b811-9dad-11d1-80b4-00c04fd430c8',
    ]);
  });

  test('decimal fields keep their exact digits', () {
    expect(results['amount'], '12345678901234567890.1');
    expect(results['amountSum'], '0.3');
    expect(results['tax'], '0.1');
  });

  test('a model encodes back to its wire form', () {
    expect(jsonDecode(results['roundTrip'] as String), {
      'id': '6ba7b810-9dad-11d1-80b4-00c04fd430c8',
      'amount': '12345678901234567890.1',
      'tax': 0.1,
      'lineIds': [
        '6ba7b810-9dad-11d1-80b4-00c04fd430c8',
        '6ba7b811-9dad-11d1-80b4-00c04fd430c8',
      ],
      'lineAmounts': ['0.1', '0.2'],
      'owner': '6ba7b811-9dad-11d1-80b4-00c04fd430c8',
    });
  });

  test('path and query parameters are sent as text', () {
    final get = Map.from((results['requests'] as List).first as Map);
    expect(get['path'], '/invoices/6ba7b810-9dad-11d1-80b4-00c04fd430c8');
    expect(
      get['query'],
      'customerId=6ba7b811-9dad-11d1-80b4-00c04fd430c8&minAmount=0.3',
    );
  });

  test('a request body is sent in its wire form', () {
    final put = Map.from((results['requests'] as List).last as Map);
    expect(put['path'], '/invoices/6ba7b811-9dad-11d1-80b4-00c04fd430c8');
    expect(jsonDecode(put['body'] as String), {
      'id': '6ba7b810-9dad-11d1-80b4-00c04fd430c8',
      'amount': '1.5',
      'tax': 0.25,
      'lineIds': ['6ba7b811-9dad-11d1-80b4-00c04fd430c8'],
    });
  });
}

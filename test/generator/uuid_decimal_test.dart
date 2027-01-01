import 'package:dart_openapi_generator/src/decimal_type.dart';
import 'package:dart_openapi_generator/src/uuid_type.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';

void main() {
  group('strong types (default)', () {
    late Map<String, String> files;

    setUpAll(() async {
      files = (await generateFixture('uuid_decimal.yaml')).files;
    });

    test('uuid and decimal properties get their strong type', () {
      final invoice = files['models/invoice.dart']!;
      expect(invoice, contains("import 'package:decimal/decimal.dart';"));
      expect(invoice, contains("import 'package:uuid/uuid_value.dart';"));
      expect(invoice, contains('final UuidValue id;'));
      expect(invoice, contains('final UuidValue? owner;'));
      expect(invoice, contains('final Decimal amount;'));
      expect(invoice, contains('final Decimal? tax;'));
      expect(invoice, contains('final List<UuidValue>? lineIds;'));
      expect(invoice, contains('final List<Decimal>? lineAmounts;'));
    });

    test('they are decoded from and encoded to their wire form', () {
      final invoice = files['models/invoice.dart']!;
      expect(invoice, contains("UuidValue.fromString(json['id'] as String)"));
      expect(invoice, contains("'id': id.uuid"));
      expect(invoice, contains("Decimal.parse(json['amount'] as String)"));
      expect(invoice, contains("'amount': amount.toString()"));
      // A number-typed decimal is a JSON number on the wire.
      expect(invoice, contains("Decimal.parse(json['tax'].toString())"));
      expect(invoice, contains('tax!.toDouble()'));
    });

    test('a model with such fields is not const', () {
      expect(files['models/invoice.dart'], isNot(contains('const Invoice(')));
    });

    test('path and query parameters are typed and sent as text', () {
      final api = files['services/invoices_api.dart']!;
      expect(api, contains("import 'package:decimal/decimal.dart';"));
      expect(api, contains("import 'package:uuid/uuid_value.dart';"));
      expect(api, contains('UuidValue invoiceId'));
      expect(api, contains('UuidValue? customerId'));
      expect(api, contains('Decimal? minAmount'));
      expect(api, contains('Uri.encodeComponent(invoiceId.toString())'));
      expect(api, contains('customerId?.toString()'));
    });
  });

  group('strong types in arrays, bodies and names', () {
    late Map<String, String> files;

    setUpAll(() async {
      files = (await generateFixture('uuid_decimal_nested.yaml')).files;
    });

    test(
      'nested arrays and array map values are encoded down to the leaves',
      () {
        final grid = files['models/grid.dart']!;
        expect(
          grid,
          contains('matrix!.map((e) => e.map((e1) => e1.uuid).toList())'),
        );
        expect(grid, contains('MapEntry(k, v.map((e1) => e1.uuid).toList())'));
      },
    );

    test('a query array of uuids imports the package', () {
      final api = files['services/entries_api.dart']!;
      expect(api, contains('List<UuidValue>? ids'));
      expect(api, contains("import 'package:uuid/uuid_value.dart';"));
    });

    test('scalar and array bodies are written as wire values', () {
      final api = files['services/rates_api.dart']!;
      expect(api, contains("import 'package:decimal/decimal.dart';"));
      expect(api, contains("import 'package:uuid/uuid_value.dart';"));
      expect(api, contains('ApiJsonBody(body.toDouble(),'));
      expect(api, contains('body.map((e0) => e0.uuid).toList()'));
    });

    test('a schema named Decimal does not shadow the package type', () {
      final all = files.values.join('\n');
      expect(all, isNot(contains('typedef Decimal = Decimal')));
      expect(files.keys, isNot(contains('models/decimal.dart')));
    });
  });

  test('numeric decimal inline maps keep num with the string setting', () async {
    final fixture = await generateFixture(
      'lenient_union.yaml',
      decimalType: DecimalType.string,
    );
    final source = fixture.files['models/portfolio.dart']!;
    expect(source, contains('final Map<String, num>? decimalNumbers;'));
    expect(
      source,
      matches(
        RegExp(
          r"_mapFromJson<num>\(\s*json\['decimalNumbers'\], \(v\) => v as num\)",
        ),
      ),
    );
  });

  group('string types', () {
    late Map<String, String> files;

    setUpAll(() async {
      files =
          (await generateFixture(
            'uuid_decimal.yaml',
            uuidType: UuidType.string,
            decimalType: DecimalType.string,
          )).files;
    });

    test('keep the previous String output without any package import', () {
      final invoice = files['models/invoice.dart']!;
      expect(invoice, contains('final String id;'));
      expect(invoice, contains('final String amount;'));
      expect(invoice, contains('final double? tax;'));
      final amounts = files['models/amounts.dart']!;
      expect(amounts, contains('final num? amount;'));
      expect(amounts, contains('final num? tax;'));
      expect(amounts, isNot(contains('package:decimal')));
      expect(invoice, isNot(contains('package:uuid')));
      expect(invoice, isNot(contains('package:decimal')));
      expect(
        files['services/invoices_api.dart'],
        isNot(contains('package:uuid')),
      );
    });
  });
}

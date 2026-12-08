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
      expect(invoice, isNot(contains('package:uuid')));
      expect(invoice, isNot(contains('package:decimal')));
      expect(
        files['services/invoices_api.dart'],
        isNot(contains('package:uuid')),
      );
    });
  });
}

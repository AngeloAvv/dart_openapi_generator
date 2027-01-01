// Driver of test/e2e/uuid_decimal_e2e_test.dart. Not analyzed in place: the
// test copies it next to the code generated from `uuid_decimal.yaml`, then
// runs it in its own isolate. It decodes an invoice with uuid and decimal
// fields, sends one back, and reports what went on the wire.
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:decimal/decimal.dart';
import 'package:dio/dio.dart';
import 'package:uuid/uuid_value.dart';

import 'generated/generated.dart';

const _id = '6ba7b810-9dad-11d1-80b4-00c04fd430c8';
const _owner = '6ba7b811-9dad-11d1-80b4-00c04fd430c8';

class _RecordingAdapter implements HttpClientAdapter {
  final requests = <Map<String, Object?>>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final body = BytesBuilder();
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        body.add(chunk);
      }
    }
    requests.add({
      'method': options.method,
      'path': options.uri.path,
      'query': options.uri.query,
      'body': utf8.decode(body.takeBytes()),
    });
    return ResponseBody.fromString(
      jsonEncode({
        'id': _id,
        'owner': _owner,
        'amount': '12345678901234567890.10',
        'tax': 0.1,
        'lineIds': [_id, _owner],
        'lineAmounts': ['0.1', '0.2'],
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final adapter = _RecordingAdapter();
  final dio = Dio(BaseOptions(baseUrl: 'https://api.example.com'))
    ..httpClientAdapter = adapter;
  final client = ApiClient(transport: DioTransport(dio));

  final invoice = await client.invoices.getInvoice(
    UuidValue.fromString(_id),
    customerId: UuidValue.fromString(_owner),
    minAmount: Decimal.parse('0.30'),
  );
  final updated = await client.invoices.updateInvoice(
    UuidValue.fromString(_owner),
    Invoice(
      id: UuidValue.fromString(_id),
      amount: Decimal.parse('1.5'),
      tax: Decimal.parse('0.25'),
      lineIds: [UuidValue.fromString(_owner)],
    ),
  );

  final amounts = Amounts.fromJson({'amount': 1.25, 'tax': 2, 'plain': 3});
  final Decimal amount = (amounts.amount as AmountsAmountDouble).value;
  final int tax = (amounts.tax as AmountsTaxInt).value;
  final num? plain = amounts.plain;
  port.send({
    'amounts': [
      amount == Decimal.parse('1.25'),
      tax,
      plain,
      jsonEncode(amounts.toJson()),
    ],
    'id': invoice.id.uuid,
    'owner': invoice.owner?.uuid,
    // 0.1 + 0.2 is not 0.3 as doubles: the decimals add up exactly.
    'amountSum': (invoice.lineAmounts![0] + invoice.lineAmounts![1]).toString(),
    'amount': invoice.amount.toString(),
    'tax': invoice.tax.toString(),
    'lineIds': [for (final id in invoice.lineIds!) id.uuid],
    'roundTrip': jsonEncode(updated.toJson()),
    'requests': adapter.requests,
  });
}

// Driver of test/e2e/non_component_refs_e2e_test.dart. Not analyzed in place:
// the test copies it next to the code generated from
// `non_component_refs.yaml`, then runs it in its own isolate.
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'generated/generated.dart';

class _Adapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    jsonEncode({
      'id': 'o1',
      'billing': {'street': 'Main St'},
      'shipping': {'street': 'Side St'},
      'contact': {'email': 'a@example.com'},
      'pet': {'kind': 'cat', 'lives': 9},
      'lines': [
        {
          'sku': 'x',
          'next': {'sku': 'y'},
        },
      ],
    }),
    200,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );

  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final client = ApiClient(
    transport: DioTransport(
      Dio(BaseOptions(baseUrl: 'https://api.example.com'))
        ..httpClientAdapter = _Adapter(),
    ),
  );
  final order = await client.orders.getOrder('o1');
  final OrderAddress2? billing = order.billing;
  final OrderOwner? contact = order.contact;
  final OrderLine line = order.lines!.single;

  port.send({
    'billing': billing?.street,
    'shipping': order.shipping?.street,
    'contact': contact?.email,
    'pet': switch (order.pet) {
      OrderCat(:final lives) => lives,
      _ => null,
    },
    'line': line.sku,
    'next': line.next?.sku,
    'roundTrip': order.toJson(),
  });
}

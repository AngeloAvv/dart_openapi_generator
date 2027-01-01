// Driver of test/e2e/inline_schemas_e2e_test.dart, run next to the code
// generated from `inline_schemas.yaml`.
import 'dart:convert';
import 'dart:isolate';

import 'package:dio/dio.dart';

import 'generated/generated.dart';

final class _Adapter implements HttpClientAdapter {
  Object? sent;
  String reply = '{}';

  @override
  Future<ResponseBody> fetch(RequestOptions options, _, __) async {
    sent = jsonDecode(jsonEncode(options.data));
    return ResponseBody.fromString(
      reply,
      200,
      headers: {
        'content-type': ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final [order as Map, node as Map, mixed as Map] =
      jsonDecode(args.single) as List;
  Order decode() => Order.fromJson(Map<String, dynamic>.from(order));
  final decoded = decode();
  final OrderNested nested = decoded.nested;
  final OrderNestedDeeper? deeper = nested.deeper;
  final List<OrderLinesItem>? lines = decoded.lines;
  final Map<String, OrderStockValue>? stock = decoded.stock;
  final OrderExtended? extended = decoded.extended;
  final List<OrderEntriesItem>? entries = decoded.entries;
  final Map<String, OrderLookupValue>? lookup = decoded.lookup;
  final Base? original = decoded.original;
  final Base? nullBase = decoded.nullBase;
  final List<Base?>? nullBases = decoded.nullBases;

  final tree = Node.fromJson(Map<String, dynamic>.from(node));
  final branches = Mixed.fromJson(Map<String, dynamic>.from(mixed));
  final adapter = _Adapter();
  final api =
      ApiClient(
        transport: DioTransport(
          Dio(BaseOptions(baseUrl: 'https://api.test'))
            ..httpClientAdapter = adapter,
        ),
      ).orders;
  adapter.reply = '{"summary":{"total":2},"failures":[{"reason":"r"}]}';
  final created = await api.createOrders([
    const CreateOrdersRequestItem(sku: 's'),
  ]);
  final sent = adapter.sent;
  adapter.reply = '{"a":{"place":{"shelf":3}}}';
  final available = await api.getStock();

  port.send({
    'extras': [
      extended!.additionalProperties['n'],
      entries!.single.additionalProperties['n'],
      lookup!['key']!.additionalProperties['n'],
      original?.id,
    ],
    'order': jsonEncode(decoded.toJson()),
    'node': jsonEncode(tree.toJson()),
    'mixed': jsonEncode(branches.toJson()),
    'branches': [
      for (final value in branches.values!)
        switch (value) {
          MixedValuesItemVariant0(:final a, :final b) => [a, b?.c],
          MixedValuesItemVariant1variant0(:final d) => d,
          MixedValuesItemVariant1int(:final value) => value,
          MixedValuesItemString(:final value) => value,
        },
    ],
    'nested': switch (branches.nested) {
      MixedNestedVariant0(:final extra, :final values) => [
        extra,
        values?.length,
      ],
      _ => null,
    },
    'forest':
        Forest.fromJson([
          {
            'kids': ['leaf', <Object?>[]],
          },
        ]).toJson(),
    'chain':
        Chain.fromJson({
          'link': {
            'next': {'next': 'end'},
          },
        }).toJson(),
    'equal': decoded == decode() && decoded.hashCode == decode().hashCode,
    'copy': nested.copyWith(a: 'z').a,
    'deeper': deeper?.b,
    'state': nested.state == OrderNestedState.open,
    'sku': lines?.single.sku,
    'stock': stock?['s']?.count,
    'payment': decoded.payment is OrderPaymentVariant0,
    'tags': [
      for (final tag in decoded.tags!)
        switch (tag) {
          OrderTagsItemString(:final value) => value,
          Base(:final id) => 'base $id',
        },
    ],
    'nullBase': nullBase,
    'nullBases': [for (final base in nullBases!) base?.id],
    'composed': [decoded.composed?.id, decoded.composed?.extra],
    'either': tree.either is Node,
    'extended': tree.extended?.name,
    'sent': sent,
    'created': [created.summary?.total, created.failures?.single.reason],
    'available': available['a']?.place?.shelf,
  });
}

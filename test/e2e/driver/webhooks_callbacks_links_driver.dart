import 'dart:isolate';

import 'generated/generated.dart';

void main(List<String> args, SendPort port) {
  final shipped = OrderShippedRequest.fromJson({
    'id': 1,
    'carrier': 'air',
    'address': {'city': 'Bari'},
  });
  // The static types are part of the test: a wrong one does not compile.
  final OrderShippedRequestAddress? address = shipped.address;
  final OrderShippedRequestCarrier carrier = shipped.carrier;
  port.send([
    address?.city,
    carrier.name,
    const OrderShippedResponse(accepted: true).toJson(),
    StockPostRequest.fromJson({'added': 2}).added,
    StockDeleteRequest.fromJson({'removed': 3}).removed,
    Order2Request.fromJson({'total': 1.5}).total,
    OrderRequest.fromJson({'note': 'kept'}).note,
    ItemsChangedRequestItem.fromJson({'sku': 'a'}).sku,
    StatusChangedRequest.fromJson({'status': 'done'}).status,
    SharedRequest.fromJson({'message': 'hi'}).message,
  ]);
}

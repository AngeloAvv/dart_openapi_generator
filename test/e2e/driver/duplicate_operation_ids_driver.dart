// Driver of test/e2e/duplicate_operation_ids_e2e_test.dart. Not analyzed in
// place: the test copies it next to the code generated from
// `duplicate_operation_ids.yaml`, then runs it in its own isolate. Operations
// that share an operationId must each keep a method and the models of their
// own: if the generated code does not compile, this driver does not start.
import 'dart:isolate';

import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final results = <String, Object?>{};

  // The same id in one tag: three methods, none of them overwritten.
  final a = ApiClient().a;
  results['methods'] = [
    a.getThing.runtimeType.toString(),
    a.getThing3.runtimeType.toString(),
    a.getThing4.runtimeType.toString(),
  ];

  // The same id across tags: every operation keeps its own response model.
  results['a'] = GetThingResponse.fromJson({'x': 'one'}).x;
  results['b'] = GetThing2Response.fromJson({'y': 2}).y;
  results['c'] = GetThing3Response.fromJson({'z': true}).z;
  results['request'] = GetThing4Request.fromJson({'body': 'b'}).body;

  port.send(results);
}

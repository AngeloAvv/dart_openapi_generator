// Driver of test/e2e/servers_names_e2e_test.dart. Not analyzed in place: the
// test copies it next to the code generated from `servers_names.yaml`, so it
// only compiles when the generated client has no clashing member names.
import 'dart:isolate';

import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final client = ApiClient();
  port.send({
    'servers': ApiClient.servers,
    'server0': ApiClient.server0(
      basePath: ApiClientServer0BasePath.b,
      basePath2: ApiClientServer0BasePath2.d,
      kind: ApiClientServer0Kind.in_,
    ),
    'default': ApiClient.server0(),
    'tagFields': [
      client.servers2.runtimeType.toString(),
      client.server02.runtimeType.toString(),
    ],
  });
}

// Driver of the `Foo2Api` client test in
// test/e2e/colliding_names_e2e_test.dart: a client named like the second
// service of tags `$foo` and `foo` must not be taken by that service.
import 'dart:isolate';

import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final client = Foo2Api();
  port.send({
    'client': client.runtimeType.toString(),
    'services': [
      client.foo.runtimeType.toString(),
      client.foo3.runtimeType.toString(),
    ],
  });
}

// Driver of the `dio_` client test in test/e2e/colliding_names_e2e_test.dart:
// a client named like the prefix `package:dio` is imported with must still
// compile, with the interceptors of its auth helpers.
import 'dart:isolate';

import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  port.send({'client': dio_().runtimeType.toString()});
}

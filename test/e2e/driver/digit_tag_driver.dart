// Driver of the digit tag test in test/e2e/reserved_names_e2e_test.dart: a tag
// that starts with a digit must still name a valid service class.
import 'dart:isolate';

import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  port.send({'service': ApiClient().n2fa.runtimeType.toString()});
}

// Driver of test/e2e/read_write_only_e2e_test.dart. Not analyzed in place: the
// test copies it next to the code generated from `read_write_only.yaml`, then
// runs it in its own isolate.
import 'dart:isolate';

import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final results = <String, Object?>{};

  // A readOnly property is not supplied by the caller and is never sent.
  final request = User(email: 'a@example.com', password: 's3cret');
  results['request json'] = request.toJson();

  // The response carries the readOnly id and no writeOnly password.
  final response = User.fromJson({'id': '1', 'email': 'a@example.com'});
  results['response id'] = response.id;
  results['response password'] = response.password;

  // Even when the server echoes a readOnly property it is not sent back.
  results['round trip json'] =
      User(id: '1', email: 'a@example.com', password: 'x').toJson();

  // A decoded response, which lacks the password, can still be copied.
  results['copy password'] = response.copyWith(email: 'b@example.com').password;

  port.send(results);
}

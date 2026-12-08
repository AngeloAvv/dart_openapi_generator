// Driver of test/e2e/descriptions_e2e_test.dart. Not analyzed in place: the
// test copies it next to the code generated from `descriptions.yaml`, then
// runs it in its own isolate. The models carry multi-line and special
// characters in their doc comments; the driver proves they still compile and
// behave.
import 'dart:isolate';

import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final user = User.fromJson({
    'id': 'u1',
    'email': 'a@example.com',
    'role': 'admin',
    'status': 'active',
  });
  final notes = Notes.fromJson({'text': 'hello'});
  port.send({
    'user email': user.email,
    'user role': user.role?.toJson(),
    'user json': user.toJson(),
    'notes text': notes.text,
    'pet': Pet.fromJson({'kind': 'Cat'}).runtimeType.toString(),
  });
}

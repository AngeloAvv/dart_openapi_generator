// Driver of test/e2e/unsafe_names_e2e_test.dart. Not analyzed in place: the
// test copies it next to the code generated from `unsafe_names.yaml`, then
// runs it in its own isolate. It round-trips models whose spec names are not
// valid Dart identifiers and reports what came back.
import 'dart:isolate';

import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final results = <String, Object?>{};

  final names = Names.fromJson({
    'user_name': 'a',
    'userName': 'b',
    'hashCode': 7,
    'toJson': 'c',
    '@type': 'at',
    'odata.type': 'dot',
    '2fa': 'digit',
    r'$ref': 'dollar',
    '==': 'eq',
    'status': 'in-progress',
  });
  results['userName'] = names.userName;
  results['userName2'] = names.userName2;
  results['hashCode_'] = names.hashCode_;
  results['toJson_'] = names.toJson_;
  results['@type'] = names.type;
  results['odata.type'] = names.odataType;
  results['2fa'] = names.n2fa;
  results[r'$ref'] = names.ref;
  results['status'] = names.status?.name;
  results['json'] = names.toJson();

  // The wire name is what travels, whatever the Dart field is called.
  results['copy'] = names.copyWith(userName2: 'z').toJson()['userName'];

  results['thing'] = ComExampleThing.fromJson({'a': 'x'}).a;
  results['digit class'] = N2fa.fromJson({'code': 'c'}).code;
  results['response'] = Response2.fromJson({'ok': true}).ok;
  results['options'] = Options2.fromJson({'verbose': true}).verbose;
  results['form data'] = FormData2.fromJson({'field': 'f'}).field;
  results['api client'] = ApiClient2.fromJson({'name': 'n'}).name;
  results['pet api'] = PetApi2.fromJson({'name': 'n'}).name;
  results['client'] = ApiClient().runtimeType.toString();

  results['enum in-progress'] = Status.fromJson('in-progress').name;
  results['enum in_progress'] = Status.fromJson('in_progress').name;
  results['enum values'] = Status.fromJson('values').toJson();
  results['enum 2xx'] = Status.fromJson('2xx').toJson();
  results['enum empty'] = Status.fromJson('').toJson();

  port.send(results);
}

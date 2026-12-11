// Driver of test/e2e/colliding_names_e2e_test.dart. Not analyzed in place: the
// test copies it next to the code generated from `colliding_names.yaml`, then
// runs it in its own isolate. Spec names that collide once converted must
// each keep a class, a file, a field, a method and a parameter of their own:
// if the generated code does not compile, this driver does not start.
import 'dart:isolate';

import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final results = <String, Object?>{};

  // Tags `$foo` and `foo`, `pet.store` and `pet/store`: two services each.
  final client = ApiClient();
  results['services'] = [
    client.foo.runtimeType.toString(),
    client.foo2.runtimeType.toString(),
    client.petStore.runtimeType.toString(),
    client.petStore2.runtimeType.toString(),
  ];

  // Operations `$fetch` and `fetch` of one tag, and an id with no letter.
  final foo2 = client.foo2;
  results['methods'] = [
    foo2.fetch.runtimeType.toString(),
    foo2.fetch2.runtimeType.toString(),
    foo2.getPunctuation.runtimeType.toString(),
  ];
  // Parameters `a.b`, `a/b` and `a-b`, and `cancel.token`.
  results['search'] = foo2.search.runtimeType.toString();

  // Schemas `AB`, `ab` and `a_b2`: three models, three files.
  results['models'] = [
    Ab.fromJson({'name': 'x'}).name,
    Ab3.fromJson({'name': 'y'}).name,
    AB2.fromJson({'name': 'z'}).name,
  ];
  results['A'] = A.fromJson({'b/c': 'v'}).toJson();
  results['A/b'] = AB4.fromJson({'c': 'w'}).c;

  // An enum named `Argument.Error` does not hide the core ArgumentError.
  results['argument error'] = ArgumentError2.fromJson('one').name;
  try {
    ArgumentError2.fromJson('none');
  } on ArgumentError catch (e) {
    results['unknown value'] = e.message;
  }

  // `copyWith` is a valid enum value; `$` and `\` survive in the wire value.
  results['copyWith'] = Mode.copyWith.toJson();
  results['dollar'] = Mode.fromJson(r'$dollar').toJson();
  results['backslash'] = Mode.fromJson(r'back\slash').toJson();
  results['quote'] = Mode.fromJson("it's").toJson();

  // A discriminator property with an apostrophe.
  final circle = Shape.fromJson({"kind's": 'Circle', 'radius': 1});
  results['shape'] = circle.runtimeType.toString();
  try {
    Shape.fromJson({'radius': 1});
  } on ArgumentError catch (e) {
    results['missing'] = e.message;
  }
  try {
    Shape.fromJson({"kind's": 'Triangle'});
  } on ArgumentError catch (e) {
    results['unknown'] = e.message;
  }

  port.send(results);
}

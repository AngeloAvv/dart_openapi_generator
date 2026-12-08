// Driver of test/e2e/allof_inheritance_e2e_test.dart. Not analyzed in place:
// the test copies it next to the code generated from
// `allof_inheritance.yaml`, then runs it in its own isolate. It round-trips a
// three-level hierarchy and reports what survived.
import 'dart:isolate';

import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final results = <String, Object?>{};

  final dog = Dog.fromJson({'id': 'd1', 'name': 'Rex', 'bark': true});
  results['dog id'] = dog.id;
  results['dog name'] = dog.name;
  results['dog bark'] = dog.bark;
  results['dog json'] = dog.toJson();

  final pet = Pet.fromJson({'id': 'p1', 'name': 'Tom'});
  results['pet json'] = pet.toJson();

  final collar = Collar.fromJson({
    'label': 'x',
    'color': 'red',
    'additionalProperties': {'weight': 3},
  });
  results['collar color'] = collar.color;
  results['collar extra'] = collar.additionalProperties;

  port.send(results);
}

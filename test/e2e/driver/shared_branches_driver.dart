// Driver of test/e2e/oneof_shared_branches_e2e_test.dart. Not analyzed in
// place: the test copies it next to the code generated from
// `oneof_shared_branches.yaml`, then runs it in its own isolate. It decodes
// payloads through the generated unions and reports which variant each one
// became.
import 'dart:isolate';

import 'generated/generated.dart';

/// The variant [pet] decoded into, as a plain string the test can compare.
String _variant(Object pet) => pet.runtimeType.toString();

Future<void> main(List<String> args, SendPort port) async {
  final results = <String, Object?>{};

  results['pet cat'] = _variant(Pet.fromJson({'species': 'Cat', 'lives': 9}));
  results['pet dog'] = _variant(
    Pet.fromJson({'species': 'Dog', 'barks': true}),
  );
  results['zoo dog'] = _variant(Zoo.fromJson({'species': 'Dog'}));
  results['fish goldfish'] = _variant(Fish.fromJson({'species': 'Goldfish'}));
  results['fish cat'] = _variant(Fish.fromJson({'species': 'Cat'}));
  // No discriminator: the first branch that decodes wins.
  results['plain'] = _variant(Plain.fromJson({'species': 'Cat', 'lives': 9}));

  // The same branch is a member of every union that lists it.
  final cat = Pet.fromJson({'species': 'Cat', 'lives': 9});
  results['cat is plain'] = cat is Plain;
  results['cat is zoo'] = cat is Zoo;
  results['cat lives'] = cat is Cat ? cat.lives : null;

  String unknown;
  try {
    Pet.fromJson({'species': 'Bird'});
    unknown = 'decoded';
  } on ArgumentError catch (e) {
    unknown = e.message.toString();
  }
  results['unknown'] = unknown;

  port.send(results);
}

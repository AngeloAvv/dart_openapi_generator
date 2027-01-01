import 'dart:isolate';

import 'generated/generated.dart';

void main(List<String> args, SendPort port) {
  Object? fails(Object? Function() body) {
    try {
      body();
      return null;
    } catch (error) {
      return '$error';
    }
  }

  Map<String, Object?> decoded(Object value, Map<String, dynamic> json) => {
    'type': '${value.runtimeType}',
    'json': json,
  };

  final cat = {'kind': 'Cat', 'meows': true, 'petId': 1, 'status': 'sold'};
  final pet = Pet.fromJson(cat);
  final anyDog = AnyPet.fromJson({'kind': 'x', 'meows': true, 'petId': 2});
  final nullable = NullablePet.fromJson({'kind': 'x', 'meows': true});
  final shape = Shape.fromJson({'kind': 'Circle', 'id': 'a', 'radius': 2});
  final inline = InlinePet.fromJson({'petId': 3, 'fins': 2});
  final full = FullPet.fromJson({'kind': 'x', 'meows': true, 'b': 'y'});
  final response = GetPetResponse.fromJson({
    'kind': 'x',
    'meows': true,
    'petId': 4,
  });
  final holder = Holder.fromJson({
    'same': {'b': 'a'},
    'more': {'b': 'a', 'c': 1},
    'list': [
      {'d': 2},
    ],
    'pet': {'kind': 'x', 'meows': false, 'petId': 5},
  });
  final booleans = Booleans.fromJson({
    'x': 1,
    'y': [true],
    'gone': 'ignored',
    'list': [1, 'two'],
  });
  String decodedAs(Object value) => '${value.runtimeType}';

  port.send({
    'Pet': decoded(pet, pet.toJson()),
    'Pet.petId': pet.petId,
    'Pet.status': pet.status?.toJson(),
    'Pet without petId': fails(() => Pet.fromJson({'kind': 'Cat'})),
    'AnyPet': decoded(anyDog, anyDog.toJson()),
    'NullablePet': decoded(nullable, nullable.toJson()),
    'Holder without pet': Holder.fromJson({}).pet,
    'Shape': decoded(shape, shape.toJson()),
    'Shape.id': shape.id,
    'Square': decodedAs(Shape.fromJson({'kind': 'Square', 'id': 'b'})),
    'InlinePet': decoded(inline, inline.toJson()),
    'FullPet': decoded(full, full.toJson()),
    'FullPet.b': full.b,
    'BasePet':
        BasePet.fromJson({'kind': 'x', 'meows': true, 'b': 'z'}).toJson(),
    'BaseAnyPet':
        BaseAnyPet.fromJson({'kind': 'x', 'meows': true, 'b': 'z'}).toJson(),
    'RefPet': RefPet.fromJson({'kind': 'x', 'meows': true, 'b': 'z'}).toJson(),
    'response': decoded(response, response.toJson()),
    'response.petId': response.petId,
    'holder': holder.toJson(),
    'Ordered': decodedAs(
      Ordered.fromJson({'id': '1', 'size': 'a', 'weight': 'b'}),
    ),
    'Contact': Contact.fromJson({'phone': '1'}).toJson(),
    'Extended': const Extended(extra: 'e', b: 'b').toJson(),
    'Extended without extra': fails(() => Extended.fromJson({'b': 'b'})),
    'Composed': Composed.fromJson({'kind': 'k', 'b': 'b'}).toJson(),
    'RepeatedPet': decodedAs(RepeatedPet.fromJson({'kind': 'Cat'})),
    'Cat': const Cat(kind: 'Cat').toJson(),
    'Partial': {
      for (final kind in ['kitty', 'Cat', 'Dog'])
        kind: decodedAs(Partial.fromJson({'kind': kind})),
    },
    'Partial kept value': Partial.fromJson({'kind': 'kitty'}).toJson(),
    'AnyPartial': {
      for (final kind in ['Dog', 'Cat'])
        kind: decodedAs(AnyPartial.fromJson({'kind': kind})),
    },
    'MappedPet': {
      for (final kind in ['kitty', 'Cat', 'Dog'])
        kind: decodedAs(MappedPet.fromJson({'kind': kind})),
    },
    'Animal': {
      for (final kind in ['kitty', 'Lion', 'Bear'])
        kind: decodedAs(Animal.fromJson({'kind': kind})),
    },
    'unknown Animal': fails(() => Animal.fromJson({'kind': 'Wolf'})),
    'booleans': booleans.toJson(),
    'Choice': {
      'meows': decodedAs(Choice.fromJson({'kind': 'x', 'meows': true})),
    },
    'Loose': Loose.fromJson(5).toJson(),
  });
}

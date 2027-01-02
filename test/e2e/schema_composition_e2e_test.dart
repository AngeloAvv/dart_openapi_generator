import 'package:test/test.dart';

import '../support/e2e.dart';

/// Compiles and runs the code generated from `schema_composition.yaml` (see
/// `driver/schema_composition_driver.dart`): keywords beside `oneOf`, `anyOf`
/// and `$ref`, partial discriminator mappings and boolean schemas.
void main() {
  late Map<Object?, Object?> results;

  setUpAll(() async {
    results =
        await runDriver('schema_composition_driver.dart', [
              const DriverFixture('schema_composition.yaml', 'generated'),
            ])
            as Map<Object?, Object?>;
  });

  void roundTrip(String key, String type, Map<String, Object?> json) =>
      expect(results[key], {'type': type, 'json': json});

  test('properties beside oneOf are part of every variant', () {
    roundTrip('Pet', 'PetCat', {
      'kind': 'Cat',
      'meows': true,
      'petId': 1,
      'status': 'sold',
    });
    expect(results['Pet.petId'], 1);
    expect(results['Pet.status'], 'sold');
    expect(results['Pet without petId'], contains('PetCat.petId'));
  });

  test('properties beside anyOf decide and survive the decoding', () {
    roundTrip('AnyPet', 'AnyPetCat', {'kind': 'x', 'meows': true, 'petId': 2});
  });

  test('a nullable union keeps the shared properties', () {
    roundTrip('NullablePet', 'NullablePetCat', {'kind': 'x', 'meows': true});
    expect(results['Holder without pet'], isNull);
  });

  test('inline branches get the shared properties', () {
    roundTrip('InlinePet', 'InlinePetVariant1', {'fins': 2, 'petId': 3});
  });

  test('the most specific variant is tried first', () {
    expect(results['Ordered'], 'OrderedLarge');
  });

  test('a subtype that extends its union is reused', () {
    roundTrip('Shape', 'Circle', {'kind': 'Circle', 'id': 'a', 'radius': 2});
    expect(results['Shape.id'], 'a');
    expect(results['Square'], 'Square');
  });

  test('allOf beside a union', () {
    expect(results['BasePet'], {'b': 'z', 'kind': 'x', 'meows': true});
    expect(results['BaseAnyPet'], {'b': 'z', 'kind': 'x', 'meows': true});
    roundTrip('FullPet', 'FullPetCat', {'b': 'y', 'kind': 'x', 'meows': true});
    expect(results['FullPet.b'], 'y');
  });

  test('inline unions in bodies and properties', () {
    roundTrip('response', 'GetPetResponseCat', {
      'kind': 'x',
      'meows': true,
      'petId': 4,
    });
    expect(results['response.petId'], 4);
    expect((results['holder'] as Map)['pet'], {
      'kind': 'x',
      'meows': false,
      'petId': 5,
    });
  });

  test('branches that only constrain leave a plain class', () {
    expect(results['Contact'], {'phone': '1'});
  });

  test('keywords beside a \$ref', () {
    expect(results['Extended'], {'b': 'b', 'extra': 'e'});
    expect(results['Extended without extra'], contains('Extended.extra'));
    expect(results['Composed'], {'b': 'b', 'kind': 'k'});
    expect(results['RefPet'], {'b': 'z', 'kind': 'x', 'meows': true});
    final holder = results['holder'] as Map;
    expect(holder['same'], {'b': 'a'});
    expect(holder['more'], {'b': 'a', 'c': 1});
    expect(holder['list'], [
      {'d': 2},
    ]);
  });

  test('a variant is unchanged outside a union that adds to it', () {
    expect(results['Cat'], {'kind': 'Cat'});
    expect(results['RepeatedPet'], 'Cat');
  });

  test('a partial mapping keeps the implicit names', () {
    expect(results['Partial'], {'kitty': 'Cat', 'Cat': 'Cat', 'Dog': 'Dog'});
    expect(results['Partial kept value'], {'kind': 'kitty'});
    expect(results['MappedPet'], {
      'kitty': 'MappedPetCat',
      'Cat': 'MappedPetCat',
      'Dog': 'MappedPetDog',
    });
  });

  test('an explicit mapping key wins over an implicit name', () {
    expect(results['AnyPartial'], {'Dog': 'Cat', 'Cat': 'Cat'});
  });

  test('every subtype of an allOf base is a variant', () {
    expect(results['Animal'], {
      'kitty': 'Lion',
      'Lion': 'Lion',
      'Bear': 'Bear',
    });
    expect(results['unknown Animal'], contains('Wolf'));
  });

  test('boolean schemas', () {
    expect(results['booleans'], {
      'x': 1,
      'y': [true],
      'list': [1, 'two'],
    });
    expect(results['Choice'], {'meows': 'Cat'});
    expect(results['Loose'], 5);
  });
}

import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

void main() {
  test(
    'local schemas share a type across paths, cycles and name collisions',
    () async {
      final generated = await generateFixture('local_refs/api.yaml');
      final result = await runGeneratedSource(generated.files, r"""
import 'dart:isolate';
import 'generated/generated.dart';

void main(List<String> args, SendPort port) {
  final directory = Directory.fromJson({
    'owner': {
      'name': 'Alice',
      'team': {'lead': {'name': 'Bob'}, 'contact': {'id': 42}},
    },
    'deputy': {'name': 'Carol'},
  });
  final User2 owner = directory.owner!;
  final User2 deputy = directory.deputy!;
  final Team team = owner.team!;
  final User2 lead = team.lead!;
  final User contact = team.contact!;
  port.send([owner.name, deputy.name, lead.name, contact.id, owner.toJson().containsKey('name')]);
}
""");
      expect(result, ['Alice', 'Carol', 'Bob', 42, false]);
    },
  );

  test('path items keep each field relative to its own file', () async {
    final generated = await generateFixture('local_refs/items.yaml');
    final result =
        await runGeneratedDriver(generated.files, 'component_refs_driver.dart')
            as Map;
    expect(result['created'], 'created');
    expect(result['latest'], 'created');
    expect((result['requests'] as List).map((r) => r['path']), [
      '/items',
      '/items/latest',
      '/health',
    ]);
    final source = generated.files['services/items_api.dart']!;
    expect(methodSource(source, 'createItem'), contains('String? tenant'));
    expect(
      methodSource(source, 'createLatestItem'),
      contains('String? tenant'),
    );
  });

  test(
    'discriminator mappings follow the document that declares them',
    () async {
      final generated = await generateFixture('local_refs/animals.yaml');
      final result = await runGeneratedSource(generated.files, r"""
import 'dart:isolate';
import 'generated/generated.dart';

void main(List<String> args, SendPort port) {
  port.send([
    Animal.fromJson({'kind': 'bird'}),
    Animal.fromJson({'kind': 'other'}),
    Animal.fromJson({}),
    Pet.fromJson({'kind': 'feline'}),
    Pet.fromJson({}),
    Choice.fromJson({'kind': 'canine'}),
    Choice.fromJson({}),
  ].map((value) => value.runtimeType.toString()).toList());
}
""");
      expect(result, [
        'PetBird',
        'OtherAnimal',
        'PetBird',
        'PetCat',
        'PetDog',
        'PetDog',
        'PetCat',
      ]);
    },
  );

  test('an import names every alias and its recursive target', () async {
    final generated = await generateFixture('local_refs/aliased.yaml');
    final result = await runGeneratedSource(generated.files, r"""
import 'dart:isolate';
import 'generated/generated.dart';

void main(List<String> args, SendPort port) {
  final group = Group.fromJson({
    'direct': {'parent': {'name': 'Alice'}},
    'member': {'name': 'Bob'},
    'other': {'name': 'Carol'},
  });
  final accounts = <Account>[group.direct!.parent!, group.member!, group.other!];
  port.send(accounts.map((a) => a.name).toList());
}
""");
    expect(result, ['Alice', 'Bob', 'Carol']);
  });

  test('an aliased base resolves mappings from its terminal file', () async {
    final generated = await generateFixture('local_refs/aliased.yaml');
    final result = await runGeneratedSource(generated.files, r"""
import 'dart:isolate';
import 'generated/generated.dart';

void main(List<String> args, SendPort port) {
  final cat = Animal.fromJson({'kind': 'feline', 'lives': 9}) as Cat;
  final dog = Animal.fromJson({'breed': 'collie'}) as Dog;
  port.send([cat.lives, dog.breed]);
}
""");
    expect(result, [9, 'collie']);
  });
}

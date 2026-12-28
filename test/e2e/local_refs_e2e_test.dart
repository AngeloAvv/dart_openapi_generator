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
}

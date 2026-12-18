import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// Compiles and runs the code generated from `component_refs.yaml` (see
/// `driver/component_refs_driver.dart`): request bodies, responses and path
/// items declared through `$ref` must produce typed, working operations.
void main() {
  late Map<String, Object?> results;
  late String items;

  setUpAll(() async {
    final generated = await generateFixture('component_refs.yaml');
    items = generated.files.values.firstWhere(
      (source) => source.contains('createItem('),
    );
    final message = await runGeneratedDriver(
      generated.files,
      'component_refs_driver.dart',
    );
    results = Map<String, Object?>.from(message as Map);
  });

  List<Map> requests() => [
    for (final r in results['requests'] as List) Map.from(r as Map),
  ];

  test('a referenced request body and response give a typed method', () {
    final signature = methodSource(items, 'createItem');
    expect(signature, contains('Future<Item> createItem('));
    expect(signature, contains('Item body'));
    expect(results['created'], 'created');
    expect(requests().first['body'], '{"id":"a"}');
  });

  test('a chain of references resolves to the same body and response', () {
    expect(methodSource(items, 'createLatestItem'), contains('Item body'));
    expect(results['latest'], 'created');
    expect(requests()[1]['path'], '/items/latest');
    expect(requests()[1]['body'], '{"id":"b"}');
  });

  test('a path item reference generates its operations', () {
    final health = requests().last;
    expect(health['method'], 'GET');
    expect(health['path'], '/health');
  });
}

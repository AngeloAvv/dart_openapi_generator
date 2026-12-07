import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixtures.dart';

/// Compiles and runs the code generated from `component_refs.yaml` (see
/// `driver/component_refs_driver.dart`): request bodies, responses and path
/// items declared through `$ref` must produce typed, working operations.
void main() {
  late Map<String, Object?> results;
  late String items;

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('component_refs_e2e');
    addTearDown(() => dir.delete(recursive: true));

    final generated = await generateFixture('component_refs.yaml');
    for (final MapEntry(:key, :value) in generated.files.entries) {
      File(p.join(dir.path, 'generated', key))
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
    }
    items =
        generated.files.entries
            .firstWhere((e) => e.value.contains('createItem('))
            .value;
    final driver = p.join(p.dirname(await fixturePath('')), 'e2e', 'driver');
    final main = File(
      p.join(driver, 'component_refs_driver.dart'),
    ).copySync(p.join(dir.path, 'main.dart'));

    final port = ReceivePort();
    final errors = ReceivePort();
    await Isolate.spawnUri(
      main.uri,
      const [],
      port.sendPort,
      packageConfig: await Isolate.packageConfig,
      onError: errors.sendPort,
    );
    final message = await Future.any([
      port.first,
      errors.first.then((error) => throw StateError('Driver failed: $error')),
    ]);
    port.close();
    errors.close();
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

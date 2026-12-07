import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixtures.dart';

/// Compiles and runs the code generated from `unsafe_names.yaml` (see
/// `driver/unsafe_names_driver.dart`): a text assertion cannot tell whether
/// names that are not valid Dart identifiers, or that collide with each other,
/// with generated members or with `package:dio`, produce code that compiles.
void main() {
  late Map<String, Object?> results;
  late Map<String, String> files;

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('unsafe_names_e2e');
    addTearDown(() => dir.delete(recursive: true));

    final generated = await generateFixture('unsafe_names.yaml');
    files = generated.files;
    for (final MapEntry(:key, :value) in generated.files.entries) {
      File(p.join(dir.path, 'generated', key))
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
    }
    final driver = p.join(p.dirname(await fixturePath('')), 'e2e', 'driver');
    final main = File(
      p.join(driver, 'unsafe_names_driver.dart'),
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

  test('properties that differ only by case or separator both survive', () {
    expect(results['userName'], 'a');
    expect(results['userName2'], 'b');
    expect(results['copy'], 'z');
  });

  test('properties named like generated members are escaped', () {
    expect(results['hashCode_'], 7);
    expect(results['toJson_'], 'c');
  });

  test('properties with non-identifier characters keep their wire name', () {
    expect(results['@type'], 'at');
    expect(results['odata.type'], 'dot');
    expect(results['2fa'], 'digit');
    expect(results[r'$ref'], 'dollar');
    final json = results['json'] as Map;
    expect(json['@type'], 'at');
    expect(json['odata.type'], 'dot');
    expect(json['2fa'], 'digit');
    expect(json[r'$ref'], 'dollar');
    expect(json['=='], 'eq');
    expect(json['hashCode'], 7);
    expect(json['toJson'], 'c');
    expect(json['user_name'], 'a');
    expect(json['userName'], 'b');
  });

  test('schema names that are not identifiers become valid class names', () {
    expect(results['thing'], 'x');
    expect(results['digit class'], 'c');
  });

  test('schemas named like package:dio exports and generated classes', () {
    expect(results['response'], isTrue);
    expect(results['options'], isTrue);
    expect(results['form data'], 'f');
    expect(results['api client'], 'n');
    expect(results['pet api'], 'n');
  });

  test('enum values that sanitize alike stay distinct', () {
    expect(results['status'], 'inProgress');
    expect(results['enum in-progress'], 'inProgress');
    expect(results['enum in_progress'], 'inProgress2');
    expect(results['enum values'], 'values');
    expect(results['enum 2xx'], '2xx');
    expect(results['enum empty'], '');
  });

  test('operationIds with `.` and `/` become valid method names', () {
    final service = files['services/pet_api.dart']!;
    expect(service, contains('petsListAll('));
    expect(service, contains('n2getThings('));
  });
}

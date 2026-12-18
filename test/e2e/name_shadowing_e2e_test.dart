import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// Compiles and runs the code generated from `name_shadowing.yaml` (see
/// `driver/name_shadowing_driver.dart`): sanitized names must not shadow the
/// client class, `dart:convert`, or the core types the generated code uses.
void main() {
  late Map<String, Object?> results;
  late Map<String, String> files;

  setUpAll(() async {
    final generated = await generateFixture(
      'name_shadowing.yaml',
      clientName: 'Function',
    );
    files = generated.files;
    final message = await runGeneratedDriver(
      files,
      'name_shadowing_driver.dart',
    );
    results = Map<String, Object?>.from(message as Map);
  });

  test('a schema named like the escaped client class gets a suffix', () {
    expect(results['model'], 'x');
  });

  test('a tag named base64 or utf8 does not shadow dart:convert', () {
    final client = files['api_client.dart']!;
    expect(client, contains('base64.encode(utf8.encode('));
    expect(client, contains(' base642 = '));
    expect(client, contains(' utf82 = '));
  });

  test('a method named jsonEncode does not shadow dart:convert', () {
    final service = files['services/_base64_api.dart']!;
    expect(service, contains('(jsonEncode(body.meta!.toJson())'));
    expect(service, contains('> jsonEncode2('));
    expect(results['client'], 'Function_');
  });

  test('fields named like core types keep copyWith compiling', () {
    expect(results['int'], 3);
    expect(results['bool'], false);
  });

  test('enums of differently split owner and property names stay apart', () {
    expect(results['red'], 'red');
    expect(results['blue'], 'blue');
  });
}

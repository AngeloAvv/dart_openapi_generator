import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// Compiles and runs the code generated from `reserved_names.yaml` (see
/// `driver/reserved_names_driver.dart`): spec names that convert to the core
/// functions the generated code calls must not shadow them, and operations
/// whose ids convert alike keep a schema each.
void main() {
  late Map<String, Object?> results;
  late Map<String, String> files;

  setUpAll(() async {
    final generated = await generateFixture('reserved_names.yaml');
    files = generated.files;
    final message = await runGeneratedDriver(
      files,
      'reserved_names_driver.dart',
    );
    results = Map<String, Object?>.from(message as Map);
  });

  test('a property named identical keeps its wire name', () {
    expect(results['identical'], 'x');
    expect(results['copy'], 'y');
    expect(results['equal'], isTrue);
  });

  test('a query parameter named jsonEncode keeps its wire name', () {
    expect(files['services/files_api.dart'], contains("['json.Encode']"));
  });

  test('operations that convert alike keep their inline schemas', () {
    expect(results['fetch'], ['x', 'y']);
    expect(results['bodies'], ['x', 'y']);
    final service = files['services/files_api.dart']!;
    expect(methodSource(service, 'fetch'), contains('FetchResponse'));
    expect(methodSource(service, 'fetch2'), contains('Fetch2Response'));
  });

  test('a tag starting with a digit gets a valid service class', () async {
    final generated = await generateFixture('digit_tag.yaml');
    final message = await runGeneratedDriver(
      generated.files,
      'digit_tag_driver.dart',
    );
    final digits = Map<String, Object?>.from(message as Map);
    expect(digits['service'], 'N2faApi');
  });
}

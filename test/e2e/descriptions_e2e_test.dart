import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// Compiles and runs the code generated from `descriptions.yaml` (see
/// `driver/descriptions_driver.dart`): doc comments built from multi-line and
/// special-character descriptions must leave the generated code valid.
void main() {
  late Map<String, Object?> results;

  setUpAll(() async {
    final generated = await generateFixture('descriptions.yaml');
    final message = await runGeneratedDriver(
      generated.files,
      'descriptions_driver.dart',
    );
    results = Map<String, Object?>.from(message as Map);
  });

  test('documented models compile and decode', () {
    expect(results['user email'], 'a@example.com');
    expect(results['user role'], 'admin');
    expect(results['user json'], containsPair('id', 'u1'));
    expect(results['notes text'], 'hello');
    expect(results['pet'], 'Cat');
  });
}

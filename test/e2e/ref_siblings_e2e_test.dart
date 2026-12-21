import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// Compiles and runs the code generated from `issue_38.json` (see
/// `driver/ref_siblings_driver.dart`): keywords next to a `$ref`.
void main() {
  late Map<String, Object?> results;

  setUpAll(() async {
    final generated = await generateFixture('issue_38.json');
    final message = await runGeneratedDriver(
      generated.files,
      'ref_siblings_driver.dart',
    );
    results = Map<String, Object?>.from(message as Map);
  });

  test('nullable references decode null', () {
    expect(results['owner'], isNull);
    expect(results['members'], [null]);
    expect(results['byRole'], {'admin': null});
  });

  test('a default applies only to a missing key', () {
    expect(results['default backup'], {'id': 42});
    expect(results['null backup'], isNull);
  });
}

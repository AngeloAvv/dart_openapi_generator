import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// Compiles and runs the code generated from `non_component_refs.yaml` (see
/// `driver/non_component_refs_driver.dart`): `$ref`s into `$defs` and into
/// nested properties must produce generated classes.
void main() {
  late Map<String, Object?> results;
  late Map<String, String> files;

  setUpAll(() async {
    final generated = await generateFixture('non_component_refs.yaml');
    files = generated.files;
    final message = await runGeneratedDriver(
      files,
      'non_component_refs_driver.dart',
    );
    results = Map<String, Object?>.from(message as Map);
  });

  test(r'a $defs target becomes a class named after its pointer', () {
    expect(results['billing'], 'Main St');
    expect(results['shipping'], 'Side St');
    expect(
      files.values.where((f) => f.contains('class OrderAddress2 ')),
      hasLength(1),
    );
  });

  test('a name taken by a component is disambiguated', () {
    expect(
      files.values.where((f) => f.contains('class OrderAddress ')),
      hasLength(1),
    );
  });

  test(
    'a discriminator mapping to pointers selects the generated variants',
    () {
      expect(results['pet'], 9);
    },
  );

  test('a pointer into a property reuses that property as a class', () {
    expect(results['contact'], 'a@example.com');
  });

  test(r'a recursive $defs schema round-trips', () {
    expect(results['line'], 'x');
    expect(results['next'], 'y');
    final roundTrip = results['roundTrip'] as Map;
    expect(roundTrip['billing'], {'street': 'Main St'});
    final lines = roundTrip['lines'] as List;
    expect(lines.single['sku'], 'x');
    expect(lines.single['next']['sku'], 'y');
  });
}

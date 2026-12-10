import 'package:test/test.dart';

import '../support/e2e.dart';

/// Compiles and runs the code generated from `oneof_shared_branches.yaml`
/// (see `driver/shared_branches_driver.dart`). Two unions listing the same
/// branches make each branch implement both: a text assertion on the source
/// cannot tell whether the `fromJson` of the discriminated one still compiles.
void main() {
  late Map<String, Object?> results;

  setUpAll(() async {
    final message = await runDriver('shared_branches_driver.dart', const [
      DriverFixture('oneof_shared_branches.yaml', 'generated'),
    ]);
    results = Map<String, Object?>.from(message as Map);
  });

  test('a discriminated union decodes the variant it names', () {
    expect(results['pet cat'], 'Cat');
    expect(results['pet dog'], 'Dog');
  });

  test('a second discriminated union over the same branches decodes too', () {
    expect(results['zoo dog'], 'Dog');
  });

  test('a union sharing a single branch keeps decoding', () {
    expect(results['fish goldfish'], 'Goldfish');
    expect(results['fish cat'], 'Cat');
  });

  test('a union without discriminator decodes by trying the variants', () {
    expect(results['plain'], 'Cat');
  });

  test('a variant is a member of every union that lists it', () {
    expect(results['cat is plain'], isTrue);
    expect(results['cat is zoo'], isTrue);
    expect(results['cat lives'], 9);
  });

  test('an unknown discriminator value is still rejected', () {
    expect(
      results['unknown'],
      allOf(contains('Unknown Pet discriminator value'), contains('Bird')),
    );
  });
}

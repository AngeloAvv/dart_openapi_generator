import 'package:test/test.dart';

import '../support/e2e.dart';

/// Compiles and runs the code generated from `allof_inheritance.yaml` (see
/// `driver/allof_driver.dart`): a three-level `allOf` hierarchy only decodes
/// and encodes its inherited properties if the generated class declares them.
void main() {
  late Map<String, Object?> results;

  setUpAll(() async {
    final message = await runDriver('allof_driver.dart', const [
      DriverFixture('allof_inheritance.yaml', 'generated'),
    ]);
    results = Map<String, Object?>.from(message as Map);
  });

  test('a grandchild decodes the properties of every ancestor', () {
    expect(results['dog id'], 'd1');
    expect(results['dog name'], 'Rex');
    expect(results['dog bark'], isTrue);
  });

  test('a grandchild encodes the properties of every ancestor', () {
    expect(results['dog json'], {'id': 'd1', 'name': 'Rex', 'bark': true});
  });

  test('a parent that extends another schema keeps its own ancestors', () {
    expect(results['pet json'], {'id': 'p1', 'name': 'Tom'});
  });

  test('additionalProperties of a member is kept', () {
    expect(results['collar color'], 'red');
    expect(results['collar extra'], {'weight': 3});
  });
}

import 'package:test/test.dart';

import '../support/e2e.dart';

/// Runs the code generated from `issue_40_positions.json` (see
/// `driver/type_arrays_driver.dart`): multi-type `type` arrays and `const`
/// without `type` round-trip.
void main() {
  late Map<String, Object?> found;

  setUpAll(() async {
    final message = await runDriver('type_arrays_driver.dart', const [
      DriverFixture('issue_40_positions.json', 'generated'),
    ]);
    found = Map<String, Object?>.from(message as Map);
  });

  test('a multi-type response list item decodes each of its types', () {
    expect(found['items'], [1, 'a']);
  });

  test('every type of a type array and every const round-trip', () {
    expect(found['first'], {
      'any': ['a'],
      'list': 'a',
      'pair': [1, 2],
      'nothing': null,
      'code': 2,
      'values': ['a', 1],
      'either': {'v': 7},
    });
    expect(found['second'], {
      'any': 'a',
      'list': [1, 'a'],
      'nothing': null,
      'either': true,
    });
  });
}

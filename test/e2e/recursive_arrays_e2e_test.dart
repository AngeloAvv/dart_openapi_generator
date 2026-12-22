import 'dart:convert';

import 'package:test/test.dart';

import '../support/e2e.dart';

/// Runs the code generated from `recursive_arrays.yaml`: a component array
/// that contains itself through inline maps compiles and round-trips, whatever
/// stands between the map and the recursion.
void main() {
  test('recursive arrays inside inline maps round-trip', () async {
    final found =
        await runDriver('recursive_arrays_driver.dart', const [
              DriverFixture('recursive_arrays.yaml', 'generated'),
            ])
            as Map;
    expect(jsonDecode(found['json'] as String), found['wire']);
    expect(found['limit'], 1);
    expect(found['smallest'], '-9223372036854775808');
  });
}

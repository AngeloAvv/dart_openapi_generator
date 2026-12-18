import 'package:test/test.dart';

import '../support/e2e.dart';

/// Compiles and runs the code generated from `servers_names.yaml` (see
/// `driver/servers_names_driver.dart`): names that clash with the members of the
/// generated client must be allocated apart.
void main() {
  late Map<String, Object?> results;

  setUpAll(() async {
    final message = await runDriver('servers_names_driver.dart', const [
      DriverFixture('servers_names.yaml', 'generated'),
    ]);
    results = Map<String, Object?>.from(message as Map);
  });

  test('a tag named like a client member gets another field name', () {
    expect(results['tagFields'], ['ServersApi', 'Server0Api']);
  });

  test('enum types and constants of colliding names are unique', () {
    expect(results['server0'], 'https://example.com/b/d/in!/x');
    expect(results['default'], 'https://example.com/a/c/value/x');
  });

  test('server enum types do not take the name of a service class', () {
    expect(results['regionService'], 'ApiClientServer1RegionApi');
  });

  test('placeholders with a dollar sign are substituted', () {
    expect(results['server1'], 'https://example.com/us/x/one/two');
    expect(results['default1'], 'https://example.com/eu/r/p/q');
  });
}

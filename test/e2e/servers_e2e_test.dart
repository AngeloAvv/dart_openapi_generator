import 'package:test/test.dart';

import '../support/e2e.dart';

/// Compiles and runs the code generated from `servers.yaml` (see
/// `driver/servers_driver.dart`) against a recording Dio adapter: the URL each
/// operation is really sent to, and the server helpers of the client.
void main() {
  late Map<String, Object?> results;

  setUpAll(() async {
    final message = await runDriver('servers_driver.dart', const [
      DriverFixture('servers.yaml', 'generated'),
    ]);
    results = Map<String, Object?>.from(message as Map);
  });

  test('an operation without servers keeps the client base URL', () {
    expect((results['urls'] as List)[0], '/ping');
  });

  test('operations under a path-level server go to that host', () {
    expect((results['urls'] as List)[1], 'https://files.example.com/files');
  });

  test('an operation-level server wins over the path-level one', () {
    expect(
      (results['urls'] as List)[2],
      'https://acme.reports.example.com/reports',
    );
  });

  test('every top-level server is exposed, variables at their default', () {
    expect(results['servers'], [
      'https://eu.api.example.com:443/v1',
      'https://sandbox.example.com/v1',
    ]);
  });

  test('a server with variables can be built with other values', () {
    expect(results['server0 default'], 'https://eu.api.example.com:443/v1');
    expect(results['server0 us'], 'https://us.api.example.com:8443/v1');
  });
}

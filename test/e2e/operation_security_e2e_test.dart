import 'package:test/test.dart';

import '../support/e2e.dart';

/// Runs the code generated from `lenient_union.yaml`, in lenient mode, against
/// a canned Dio adapter (see `driver/security_driver.dart`): a payload carrying
/// a discriminator value the client does not know decodes into `UnknownMarket`
/// instead of failing the whole response.
void main() {
  late Map<Object?, Object?> found;

  setUpAll(() async {
    final message = await runDriver('security_driver.dart', const [
      DriverFixture('operation_security.yaml', 'generated'),
    ]);
    found = Map<Object?, Object?>.from(message as Map);
  });

  Map<Object?, Object?> sent(String path) =>
      found[path] as Map<Object?, Object?>;

  test('an operation with `security: []` is sent without credentials', () {
    expect(sent('/login'), {'authorization': null, 'apiKey': null});
  });

  test('an operation without `security` gets the document-level one', () {
    expect(sent('/me'), {'authorization': 'Bearer tok', 'apiKey': null});
  });

  test('an operation overrides the document-level security', () {
    expect(sent('/reports'), {'authorization': null, 'apiKey': 'key'});
  });

  test('a requirement combining several schemes sends all of them', () {
    expect(sent('/audit'), {'authorization': 'Bearer tok', 'apiKey': 'key'});
  });

  test('optional security still sends the credentials that are configured', () {
    expect(sent('/feed'), {'authorization': 'Bearer tok', 'apiKey': null});
  });

  test('alternative requirements send the schemes of every alternative', () {
    expect(sent('/legacy'), {
      'authorization': 'Basic dXNlcjpwYXNz',
      'apiKey': 'key',
    });
  });
}

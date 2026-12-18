import 'package:test/test.dart';

import '../support/e2e.dart';

/// Compiles and runs the code generated from `read_write_only.yaml` (see
/// `driver/read_write_only_driver.dart`).
void main() {
  late Map<String, Object?> results;

  setUpAll(() async {
    final message = await runDriver('read_write_only_driver.dart', const [
      DriverFixture('read_write_only.yaml', 'generated'),
    ]);
    results = Map<String, Object?>.from(message as Map);
  });

  test(
    'a readOnly property is neither required nor sent; a writeOnly one is required to build',
    () {
      expect(results['request json'], {
        'email': 'a@example.com',
        'password': 's3cret',
      });
      expect(results['round trip json'], {
        'email': 'a@example.com',
        'password': 'x',
      });
    },
  );

  test('a response without its writeOnly property decodes', () {
    expect(results['response id'], '1');
    expect(results['response password'], isNull);
    expect(results['copy password'], isNull);
  });

  test('a required writeOnly binary property is sent in a multipart body', () {
    expect(results['file parts'], ['file']);
  });

  test('a required readOnly property still decides a oneOf dispatch', () {
    expect(results['success'], endsWith('Success'));
    expect(results['failure'], endsWith('Failure'));
    expect(results['missing readOnly'], 'threw');
  });
}

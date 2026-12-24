import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

void main() {
  test('Dio sends converted map values and JSON arrays of models', () async {
    final generated = await generateFixture('request_collections.yaml');
    const day = '2026-01-02T00:00:00.000Z';
    expect(
      await runGeneratedDriver(
        generated.files,
        'request_collections_driver.dart',
      ),
      [
        {
          'from': day,
          'x': 'dark-red',
          'filter': '{"from":"$day"}',
          'nested': '{"days":[{"from":"$day"}]}',
        },
        'from,$day',
        'application/json',
        [
          {'from': day},
        ],
        'application/json',
        [
          {'name': 'x'},
        ],
      ],
    );
  });
}

import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

void main() {
  test(
    'inline and nested maps use and round-trip their schema types',
    () async {
      final generated = await generateFixture('issue_51.yaml');
      expect(
        await runGeneratedDriver(generated.files, 'issue_51_driver.dart'),
        [
          'eu',
          10,
          2026,
          {
            'labels': {'region': 'eu'},
            'limits': {'max': 10},
            'dates': [
              {
                'batch': {'start': '2026-01-02T00:00:00.000Z'},
              },
            ],
          },
        ],
      );
    },
  );
}

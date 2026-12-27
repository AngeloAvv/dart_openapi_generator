import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

void main() {
  test(
    'inline and nested maps use and round-trip their schema types',
    () async {
      final generated = await generateFixture('inline_maps.yaml');
      expect(
        await runGeneratedDriver(generated.files, 'inline_maps_driver.dart'),
        [
          {'theme': 'dark'},
          <String, dynamic>{},
          {'theme': 'dark'},
          <String, dynamic>{},
          'eu',
          10,
          2026,
          1,
          2,
          3,
          {
            'labels': {'region': 'eu'},
            'limits': {'max': 10},
            'dates': [
              {
                'batch': {'start': '2026-01-02T00:00:00.000Z'},
              },
            ],
            'items': {
              'a': {'id': 1},
            },
            'groups': {
              'g': {
                'b': {'id': 2},
              },
            },
            'history': [
              {
                'c': {'id': 3},
              },
            ],
          },
        ],
      );
    },
  );
}

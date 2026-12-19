import 'dart:convert';

import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

void main() {
  test(
    'schema regressions compile and round-trip through generated operations',
    () async {
      final generated = await generateFixture('reported_regressions.yaml');
      expect(
        generated.files.values.any((file) => file.contains('xInternal')),
        isFalse,
      );
      expect(
        generated.files.values.any(
          (file) => file.contains('Owner at this use site.'),
        ),
        isTrue,
      );
      final results =
          await runGeneratedDriver(
                generated.files,
                'reported_regressions_driver.dart',
              )
              as List;
      results[1] = jsonDecode(results[1] as String);
      expect(results, [
        null,
        {
          'backup': {'id': 42},
          'choice': 7,
          'kind': 'document',
          'tuple': ['a', 2],
          'items': [null, false],
        },
        7,
        '2026-01-02T00:00:00.000Z',
        ['QUERY', 'COPY', 'GET'],
        {'text': 'a'},
        {'text': 'a&b'},
      ]);
    },
  );
}

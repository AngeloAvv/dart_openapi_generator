import 'dart:convert';

import 'package:test/test.dart';

import '../support/e2e.dart';

/// Runs the code generated from `issue_40_unions.json` (see
/// `driver/type_unions_driver.dart`).
void main() {
  late Map<String, Object?> found;

  setUpAll(() async {
    final message = await runDriver('type_unions_driver.dart', const [
      DriverFixture('issue_40_unions.json', 'generated'),
    ]);
    found = Map<String, Object?>.from(message as Map);
  });

  test('a union parameter is written after the value it holds', () {
    expect(found['targets'], [
      '/files/a,b%2Fc',
      '/files/a%2Fb?wrapped=3',
      '/tags/;a=x;b=2',
      '/tags/;tags=x',
      '/batch',
      '/since/2026-01-02T00%3A00%3A00.000Z?raw=c&raw=d'
          '&ids=a%7Cb&days=2026-01-02T00%3A00%3A00.000Z',
      '/since/x?raw=c&ids=a',
      '/mixed/2026-01-02T00%3A00%3A00.000Z?b=y&a=x&deep%5Ba%5D=x'
          '&since=2026-01-02T00%3A00%3A00.000Z&either=1',
      '/mixed/1?raw=r&filter=f&deep=d&either=2026-01-02T00%3A00%3A00.000Z',
      '/deep?ids=2026-01-02T00%3A00%3A00.000Z'
          '&grid%5B0%5D=2026-01-02T00%3A00%3A00.000Z&json=%5B1%5D',
      '/search?a=b+c',
      '/search?x=1',
      '/nested?mix%5B0%5D=1&json=%5B%222026-01-02T00%3A00%3A00.000Z%22%5D',
      '/items/2026-01-02T00%3A00%3A00.000Z,1?raw=2026-01-02T00:00:00.000Z'
          '&ids=2026-01-02T00%3A00%3A00.000Z&ids=1'
          '&json=%5B%222026-01-02T00%3A00%3A00.000Z%22%2C1%5D',
      '/dates',
    ]);
    expect(found['bodies'], ['["a",1]', '["2026-01-02T00:00:00.000Z",1]']);
  });

  test('a type array without null rejects a null value', () {
    expect(found['nullValue'], isTrue);
    expect(found['nullCode'], isTrue);
    expect(found['valid'], isFalse);
    expect(found['loose'], isNull);
    // The three are nullable, and a null field is left out of the JSON.
    expect(
      found['aliased'],
      jsonEncode({'deep': null, 'value': null, 'wrapped': null}),
    );
  });
}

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
    ]);
    expect(found['bodies'], ['["a",1]']);
  });

  test('a type array without null rejects a null value', () {
    expect(found['nullValue'], isTrue);
    expect(found['nullCode'], isTrue);
    expect(found['valid'], isFalse);
    expect(found['loose'], isNull);
  });
}

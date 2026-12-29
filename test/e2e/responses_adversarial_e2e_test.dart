import 'package:test/test.dart';

import '../support/e2e.dart';

/// Runs the code generated from `responses_adversarial.yaml` against canned
/// responses (see `driver/responses_adversarial_driver.dart`).
void main() {
  late Map<String, String> result;

  setUpAll(() async {
    final message = await runDriver('responses_adversarial_driver.dart', const [
      DriverFixture('responses_adversarial.yaml', ''),
    ]);
    result = Map<String, String>.from(message as Map);
  });

  void expectAll(Map<String, String> expected) {
    for (final MapEntry(:key, :value) in expected.entries) {
      expect(result[key], value, reason: key);
    }
  }

  test('colliding names and awkward parameters stay apart', () {
    expectAll({
      'tagged': 'Item(a)',
      'clashPaths': '/clash0 /clash1 /clash2 /clash3 /clash4 /clash5',
      'params':
          'response=r&data=d&e=e&source=s&status=t&error=o&utf8=u&int=i'
          '&typed=y',
      'headerNames': '0 1 2 3 4 5 6 7 8 9 10 11 12 13',
    });
  });

  test('HEAD reads the headers of a response declaring a body', () {
    expectAll({
      'head': '3',
      'headPlain':
          'throws StateError Bad state: '
          'Expected JSON response body but received null.',
      'headDefault': '4',
    });
  });

  test('lower-case status ranges are honoured', () {
    expectAll({'lower200': 'Item(a)', 'lower2xx': 'Color.red'});
  });
}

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
      'params404': 'Item(n)',
      'paramsDefault': 'Item(n)',
      'headerNames': '0 1 2 3 4 5 6 7 8 9 10 11 12 13',
    });
  });

  test('HEAD reads the headers of a response declaring a body', () {
    expectAll({
      'head': '3',
      'headPlain':
          'throws StateError Bad state: '
          'Expected JSON response body but received null.',
      'head404': 'gone',
      'headDefault': '4',
    });
  });

  test('lower-case status ranges are honoured', () {
    expectAll({
      'lower200': 'Item(a)',
      'lower2xx': 'Color.red',
      'lower4xx': 'Item(n)',
      'lower5xx': 'ReadLower5XXException',
    });
  });

  // Then the empty body: null where the schema allows it, else undecodable.
  test('error bodies of every shape are decoded', () {
    expect(
      {
        for (var status = 400; status <= 421; status++)
          status: '${result['error$status']} / ${result['empty$status']}',
      },
      {
        400: 'ReadErrorsStatus400responseItem / plain',
        401: '7 / plain',
        402: 'Color / plain',
        403: 'ReadErrorsStatus403response / plain',
        404: 'Item / null',
        405: 'Circle / plain',
        406: '6 / null',
        407: '2026-01-02T03:04:05.000Z / plain',
        408: 'UuidValue / plain',
        409: '{k: Item(n)} / plain',
        410: 'Circle / plain',
        411: 'Color / plain',
        412: '{any: 1} / null',
        413: '1.5 / plain',
        414: 'Item / plain',
        415: 'Circle / plain',
        416: 'ReadErrorsStatus416response / plain',
        417: '2.0 / plain',
        418: 'true / plain',
        419: 'Item / null',
        420: 'String / null',
        421: 'Maybe / null',
      },
    );
  });
}

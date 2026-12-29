import 'package:test/test.dart';

import '../support/e2e.dart';

/// Runs the code generated from `responses.yaml` against canned responses (see
/// `driver/responses_driver.dart`): what the methods and their `WithResponse`
/// twins return, and what they throw.
void main() {
  late Map<String, String> result;

  setUpAll(() async {
    final message = await runDriver('responses_driver.dart', const [
      DriverFixture('responses.yaml', ''),
    ]);
    result = Map<String, String>.from(message as Map);
  });

  void expectAll(Map<String, String> expected) {
    for (final MapEntry(:key, :value) in expected.entries) {
      expect(result[key], value, reason: key);
    }
  }

  test('a twin returns the status along with the body', () {
    expectAll({
      'plain': 'Item(a)',
      'twin': '200 Item(a)',
      'twin204': '204 null',
      'created': '201 Item(a)',
      'existingName': '200 ApiResponse2(m)',
      'list': '200 [Item(a)]',
      'list204': '204 null',
      'plainList': '[Item(a)]',
      'deleted': '204',
    });
  });

  test('declared headers are typed', () {
    expect(
      result['headers'],
      '7 | <a>, <b> | [a, b, c] | [1, 2] | v1 | 2026-01-02T03:04:05.000Z | '
      'State.closed | 6f9619ff-8b86-4011-b42d-00c04fc964ff | 1.5 | true | '
      'a,1 | [7] | unmodifiable',
    );
    expect(result['missingRequired'], 'Missing response header "X-Total".');
    // The 204 declares none of them.
    expect(result['missingHeaders'], 'null null null');
  });

  test('the status tells the bodies of 2xx responses apart', () {
    expectAll({
      'square': '200 Square(1)',
      'circle': '201 Circle(2)',
      'ranged200': '200 Item(a)',
      'ranged2XX': '202 Problem(x)',
      'accepted404': '404 Item(a)',
      'defaultIsSuccess': 'Item(a) 9',
    });
  });

  test('2xx responses of different media types are all decoded', () {
    expectAll({
      'mixedJson': 'Item(a)',
      'mixedJsonTwin': '200 Item(a)',
      'mixedBytes': '201 bytes(raw)',
      'mixedText': '202 hello',
      'textMixText': 'hi',
      'textMixJson': '201 Item(a)',
      'file': 'bytes(data)',
    });
  });

  test('both methods throw the exceptions of the operation', () {
    expectAll({
      'rejected': 'ApiResponseException 404',
      'rejectedTwin': 'ApiResponseException 500',
      'rejectedTyped': 'CreateItem400Exception name',
    });
  });
}

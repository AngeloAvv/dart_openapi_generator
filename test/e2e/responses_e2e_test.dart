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
    expect(result['missingRequired'], 'Missing response header "Retry-After".');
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

  test('declared error responses throw their exception', () {
    expectAll({
      'error404': '404 Problem(x) retry=3',
      'error4XX': '4XX 418 teapot',
      'errorDefault': 'default 500 Problem(x)',
      'noBody': 'delete404 gone',
      'componentResponse': 'create400 Invalid(name) name',
      'variant': 'create400 Invalid(form) null',
      'textError404': 'text404 Problem(x)',
      'textErrorDefault': 'textDefault down',
      'bytesError': 'file404 Problem(x)',
      'bytesErrorList': 'file410 [a]',
      'ranged5XX': 'ranged5XX 503',
    });
  });

  test('other rejected statuses and undecodable bodies are not masked', () {
    expectAll({
      'undeclared': 'plain 409 no',
      'errorHtml': 'plain 404 <html>',
      'errorMissingField': 'plain 500 {}',
      'errorEmpty': 'plain 500 null',
      'bytesErrorHtml': 'ApiResponseException <html>',
      'defaultRejected': 'plain 500 {name: a}',
    });
  });

  test('failures without a response are transport errors', () {
    expectAll({
      'connectionTimeout': 'transport timeout',
      'sendTimeout': 'transport timeout',
      'receiveTimeout': 'transport timeout',
      'cancel': 'transport cancelled',
      'connectionError': 'transport connection',
      'badCertificate': 'transport badCertificate',
      'unknown': 'transport unknown',
      'details': 'connectionError true GET /items/1',
      'rethrown': 'true',
    });
  });

  test('the text of an exception leaves the credentials of the URL out', () {
    expect(
      result['transportText'],
      startsWith(
        'ApiTransportException(connection): GET https://api.test/items/1: ',
      ),
    );
    expect(result['responseText'], contains('returned 418'));
    expect(result['query'], 'api_key=hidden');
    for (final key in ['transportText', 'responseText', 'redacted']) {
      expect(result[key], isNot(contains('secret')), reason: key);
      expect(result[key], isNot(contains('api_key')), reason: key);
      expect(result[key], isNot(contains('?')), reason: key);
    }
  });
}

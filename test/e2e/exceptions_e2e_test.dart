import 'package:test/test.dart';

import '../support/e2e.dart';

/// Runs the code generated from `exceptions.yaml` against canned responses (see
/// `driver/exceptions_driver.dart`): what the methods return and throw.
void main() {
  late Map<String, String> result;

  setUpAll(() async {
    final message = await runDriver('exceptions_driver.dart', const [
      DriverFixture('exceptions.yaml', ''),
    ]);
    result = Map<String, String>.from(message as Map);
  });

  void expectAll(Map<String, String> expected) {
    for (final MapEntry(:key, :value) in expected.entries) {
      expect(result[key], value, reason: key);
    }
  }

  test('successful responses are returned', () {
    expectAll({
      'plain': 'Item(a)',
      'textMixText': 'hi',
      'file': 'bytes(data)',
      'defaultIsSuccess': 'Item(a)',
    });
  });

  test('a declared error response throws its exception with a typed body', () {
    expectAll({
      'error404': '404 Problem(x) retry=3',
      'unmodifiable': 'unmodifiable',
      'error4XX': '4XX 418 teapot',
      'errorDefault': 'default 500 Problem(x)',
      'noBody': 'delete404 gone',
      'componentResponse': 'create400 Invalid(name)',
      'variant': 'create400 Invalid(form)',
      'textError404': 'text404 Problem(x)',
      'textErrorDefault': 'textDefault down',
      'textErrorEmpty': 'textDefault ',
      'plainErrorEmpty': 'plain500 ',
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
      'errorMalformed': 'transport unknown',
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
      'ApiTransportException(connection): GET https://api.test/items/1',
    );
    expect(
      result['causeText'],
      'ApiTransportException(unknown): GET https://api.test/a,b',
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

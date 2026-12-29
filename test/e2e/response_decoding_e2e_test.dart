import 'package:test/test.dart';

import '../support/e2e.dart';

/// Runs the code generated from `response_decoding.yaml` against empty and
/// malformed bodies (see `driver/response_decoding_driver.dart`).
void main() {
  late Map<String, String> result;

  setUpAll(() async {
    final message = await runDriver('response_decoding_driver.dart', const [
      DriverFixture('response_decoding.yaml', ''),
    ]);
    result = Map<String, String>.from(message as Map);
  });

  void expectBoth(String name, String expected) {
    for (final method in ['plain', 'twin']) {
      for (final body in ['empty', 'emptyJson']) {
        final key = '$name $method $body';
        expect(result[key], expected, reason: key);
      }
    }
  }

  test('an empty body of a value is null or a StateError', () {
    for (final name in [
      'int',
      'num',
      'bool',
      'enum',
      'intEnum',
      'date',
      'dateTime',
      'uuid',
      'decimal',
    ]) {
      expectBoth(name, 'StateError');
    }
    for (final name in ['nint', 'nenum', 'nuuid']) {
      expectBoth(name, '[null]');
    }
  });

  test('an empty body a decoder can take is left to it', () {
    expect(result['string plain empty'], '[]');
    expect(result['string twin empty'], '[]');
    expect(result['blankEnum plain empty'], '[BlankEnumOpResponse.enumEmpty]');
    expect(result['uri plain empty'], '[]');
    // Dio delivers this one as null.
    expect(result['string plain emptyJson'], 'StateError');
    expect(result['string twin emptyJson'], 'StateError');
  });

  test('a secondary string body keeps an empty string', () {
    for (final body in ['quotes', 'empty', 'emptyJson']) {
      expect(result['second 201 $body'], '[]', reason: body);
      expect(result['second 203 $body'], 'StateError', reason: body);
    }
    expect(result['second 202 quotes'], '[]');
    expect(result['second 202 empty'], '[]');
    expect(result['second 202 emptyJson'], '[null]');
    expect(result['bytesSecond quotes'], '[]');
    expect(result['bytesSecond empty'], '[]');
  });

  test('a JSON empty string is one for every decoder that takes it', () {
    for (final method in ['plain', 'twin']) {
      expect(result['uriReference $method quotes'], '[]', reason: method);
      expect(result['union $method quotes'], '[]', reason: method);
      expect(result['union $method emptyJson'], '[null]', reason: method);
      expect(result['anyError $method quotes'], '[]', reason: method);
      expect(result['anyError $method emptyJson'], '[null]', reason: method);
      expect(result['splitError $method quotes'], '[]', reason: method);
      expect(result['splitError $method emptyJson'], '[null]', reason: method);
      // The plain method cannot tell it from an empty body.
      expect(result['any $method quotes'], '[null]', reason: method);
    }
    for (final status in [201, 202]) {
      expect(result['bytesSecondAny $status quotes'], '[]');
      expect(result['bytesSecondAny $status emptyJson'], '[null]');
    }
  });

  test('a body that is no JSON fails alike in both methods', () {
    for (final name in ['int', 'any']) {
      expect(result['$name malformed plain'], 'transport unknown');
      expect(result['$name malformed twin'], 'transport unknown');
      expect(result['$name latin twin'], result['$name latin plain']);
    }
    expect(result['int quotes plain'], 'StateError');
    expect(result['int quotes twin'], 'StateError');
    expect(result['wrong plain'], '_TypeError');
    expect(result['wrong twin'], '_TypeError');
    expect(result['text latin twin'], result['text latin plain']);
  });

  test('headers that agree on a type but not on its format stay text', () {
    expect(result['headers'], '[String 2026-01-02T03:04:05Z String]');
  });
}

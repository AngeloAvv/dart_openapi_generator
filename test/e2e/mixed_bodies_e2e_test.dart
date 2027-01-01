import 'package:test/test.dart';

import '../support/e2e.dart';

/// The plain method of an operation whose 2xx responses have different shapes
/// decodes each by its status, as its twin does (see
/// `driver/mixed_bodies_driver.dart`).
void main() {
  late Map<String, String> result;

  setUpAll(() async {
    final message = await runDriver('mixed_bodies_driver.dart', const [
      DriverFixture('mixed_bodies.yaml', ''),
    ]);
    result = Map<String, String>.from(message as Map);
  });

  const noContent = ['204', '204json', '204text'];
  const missing = 'throws ApiDecodingException StateError';
  const mismatch = 'throws ApiDecodingException _TypeError';

  /// What [operation] does with every body, under a Dio of [base] type.
  void check(
    String operation, {
    required String onEmpty,
    String? onNoContent,
    required String onItem,
    String? onList,
  }) {
    for (final base in const ['json', 'plain']) {
      for (final body in noContent) {
        expect(
          result['$base $operation $body'],
          onNoContent ?? onEmpty,
          reason: '$base $body',
        );
      }
      expect(
        result['$base $operation 200empty'],
        onEmpty,
        reason: '$base 200empty',
      );
      expect(result['$base $operation 200item'], onItem, reason: '$base item');
      if (onList != null) {
        expect(
          result['$base $operation 200list'],
          onList,
          reason: '$base list',
        );
      }
    }
  }

  test('an empty body is null or does not decode, never a TypeError', () {
    check(
      'modelOp',
      onEmpty: missing,
      onNoContent: 'ok null',
      onItem: 'ok Item',
    );
    // No 204 is declared: one is decoded as the 200.
    for (final op in ['twoOp', 'textJsonOp', 'bytesJsonOp']) {
      check(op, onEmpty: missing, onItem: 'ok Item');
    }
    check('nullableOp', onEmpty: 'ok null', onItem: 'ok Item');
    check(
      'mapOp',
      onEmpty: missing,
      onNoContent: 'ok null',
      onItem: 'ok {name: a}',
    );
    check('anyOp', onEmpty: 'ok null', onItem: 'ok {name: a}');
    check('listOp', onEmpty: missing, onNoContent: 'ok null', onItem: mismatch);
    check('nlistOp', onEmpty: 'ok null', onItem: mismatch);
  });

  test('a scalar is read as JSON, whatever the BaseOptions ask for', () {
    check(
      'scalarOp',
      onEmpty: missing,
      onNoContent: 'ok null',
      onItem: mismatch,
    );
    check('nscalarOp', onEmpty: 'ok null', onItem: mismatch);
  });

  test('an empty text is a text', () {
    check(
      'textOp',
      onEmpty: 'ok ',
      onNoContent: 'ok null',
      onItem: 'ok {"name":"a"}',
    );
  });

  test('a body of another shape does not decode', () {
    expect(result['json modelOp 200list'], mismatch);
    expect(result['plain twoOp 200list'], mismatch);
    expect(result['json textJsonOp 200list'], mismatch);
    expect(result['json bytesJsonOp 200list'], mismatch);
  });

  test('a twin and a typed error body read an empty body as null', () {
    expect(result['twin model 200'], 'throws ApiDecodingException');
    expect(result['twin model 204'], 'ok null');
    expect(result['twin nullable 200'], 'ok null');
    expect(result['twin scalar 200'], 'throws ApiDecodingException');
    expect(result['twin any 200'], 'ok null');
    expect(result['error model'], 'ApiResponseException []');
    expect(result['error nullable'], 'null');
  });

  test('both methods ask for what reads every 2xx response', () {
    expect(result['textJson 404'], 'String a');
    expect(result['bytesJson 404'], 'Uint8List a');
    expect(result['textJson twin 404'], 'String a');
    expect(result['bytesJson twin 404'], 'Uint8List a');
    expect(result['textJson 200'], 'FormatException');
    expect(result['bytesJson 200'], 'FormatException');
    expect(result['textBytes 404'], 'Uint8List');
    expect(result['textBytes 200'], startsWith('ok hello'));
  });

  test('an empty string error body keeps the typed exception', () {
    for (final op in ['string', 'bytes', 'split']) {
      for (final method in [op, '$op twin']) {
        for (final status in [404, 410]) {
          for (final body in ['quotes', 'empty', 'emptyJson', 'null']) {
            expect(
              result['$method $status $body'],
              // Dio may deliver any of these as null, which only a nullable
              // string (410) can hold.
              status == 404
                  ? '[]'
                  : body == 'null'
                  ? '[null]'
                  : anyOf('[]', '[null]'),
              reason: '$method $status $body',
            );
          }
          expect(result['$method $status word'], '[no]');
        }
      }
    }
  });
}

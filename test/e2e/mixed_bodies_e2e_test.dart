import 'package:test/test.dart';

import '../support/e2e.dart';

/// The plain method of an operation whose 2xx responses have different shapes
/// behaves as the one of an operation with a single response (see
/// `driver/mixed_bodies_driver.dart`).
void main() {
  late Map<String, String> result;

  setUpAll(() async {
    final message = await runDriver('mixed_bodies_driver.dart', const [
      DriverFixture('mixed_bodies.yaml', ''),
    ]);
    result = Map<String, String>.from(message as Map);
  });

  const empty = ['204', '204json', '204text', '200empty'];
  const missing = 'throws StateError';
  const mismatch = 'throws ApiTransportException _TypeError';

  /// What [operation] does with every body, under a Dio of [base] type.
  void check(
    String operation, {
    required String onEmpty,
    required String onItem,
    String? onList,
    List<String> bases = const ['json', 'plain'],
  }) {
    for (final base in bases) {
      for (final body in empty) {
        expect(
          result['$base $operation $body'],
          onEmpty,
          reason: '$base $body',
        );
      }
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

  test('an empty body is null or a StateError, never a TypeError', () {
    for (final op in ['modelOp', 'twoOp', 'textJsonOp', 'bytesJsonOp']) {
      check(op, onEmpty: missing, onItem: 'ok Item');
    }
    check('nullableOp', onEmpty: 'ok null', onItem: 'ok Item');
    check('mapOp', onEmpty: missing, onItem: 'ok {name: a}');
    check('anyOp', onEmpty: 'ok null', onItem: 'ok {name: a}');
    check('listOp', onEmpty: missing, onItem: mismatch);
    check('nlistOp', onEmpty: 'ok null', onItem: mismatch);
  });

  test('a scalar is left to the BaseOptions, as before', () {
    check(
      'scalarOp',
      onEmpty: missing,
      onItem: 'throws _TypeError',
      bases: ['json'],
    );
    check(
      'nscalarOp',
      onEmpty: 'ok null',
      onItem: 'throws _TypeError',
      bases: ['json'],
    );
  });

  test('an empty text is a text', () {
    check('textOp', onEmpty: 'ok ', onItem: 'ok {"name":"a"}');
  });

  test('a body of another shape fails as the cast of Dio does', () {
    expect(result['json modelOp 200list'], mismatch);
    expect(result['plain twoOp 200list'], mismatch);
    expect(result['json textJsonOp 200list'], mismatch);
    expect(result['json bytesJsonOp 200list'], mismatch);
  });

  test('a twin and a typed error body read an empty body as null', () {
    expect(result['twin model 200'], missing);
    expect(result['twin model 204'], 'ok null');
    expect(result['twin nullable 200'], 'ok null');
    expect(result['twin scalar 200'], missing);
    expect(result['twin any 200'], 'ok null');
    expect(result['error model'], 'ApiResponseException []');
    expect(result['error nullable'], 'null');
  });

  test('the plain method asks for its own body only', () {
    expect(result['textJson 404'], 'Map a');
    expect(result['bytesJson 404'], 'Map a');
    expect(result['textJson twin 404'], 'String a');
    expect(result['bytesJson twin 404'], 'Uint8List a');
    expect(result['textJson 200'], '_TypeError');
    expect(result['bytesJson 200'], '_TypeError');
    expect(result['textBytes 404'], 'String');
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

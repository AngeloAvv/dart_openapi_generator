import 'dart:convert';

import 'package:test/test.dart';

import '../support/e2e.dart';

/// Compiles and runs the code generated from `enum_types.yaml` (see
/// `driver/enum_types_driver.dart`). Decoding a JSON number through an enum
/// typed as `String` only fails at run time.
void main() {
  late Map<String, Object?> results;

  setUpAll(() async {
    final message = await runDriver('enum_types_driver.dart', const [
      DriverFixture('enum_types.yaml', 'generated'),
    ]);
    results = Map<String, Object?>.from(message as Map);
  });

  test('integer, boolean and number enums decode their JSON values', () {
    expect(results['priority'], 'enum2');
    expect(results['level'], 'enum1');
    expect(results['flag'], 'true_');
    expect(results['ratio'], 'enum1');
    expect(results['retries'], 'enum5');
  });

  test('a null member does not make a required integer enum nullable', () {
    expect(results['rank'], 'enum2');
  });

  test('integral doubles in an integer enum become integer constants', () {
    expect(results['code'], 'enum2');
    expect(results['code json'], 2);
  });

  test('they encode back to the same JSON values', () {
    expect(results['priority json'], 2);
    expect(jsonDecode(results['json'] as String), {
      'rank': 2,
      'priority': 2,
      'level': 1,
      'flag': true,
      'ratio': 1.0,
      'retries': 5,
      'code': 2,
    });
  });

  test('a nullable enum left out stays null', () {
    expect(results['absent level'], isNull);
    expect(jsonDecode(results['sparse json'] as String), {
      'rank': 1,
      'priority': 1,
      'flag': false,
      'ratio': 0.5,
    });
  });

  test('an unknown value is still rejected', () {
    expect(results['unknown'], 'Unknown Priority value: 9');
  });

  test('a null-only request body is sent as the JSON literal null', () {
    final requests = (results['requests'] as List).cast<Map>();
    expect(requests.map((r) => r['path']), ['/clear', '/reset']);
    for (final request in requests) {
      expect(request['body'], 'null');
      expect(request['contentType'], startsWith('application/json'));
    }
  });
}

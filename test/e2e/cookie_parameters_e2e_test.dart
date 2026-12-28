import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// Runs the code generated from `cookie_parameters.yaml` against a recording
/// Dio adapter (see `driver/cookie_parameters_driver.dart`) and checks what
/// `cookie` parameters put on the wire.
void main() {
  late List<Map<String, Object?>> requests;
  late List<String> warnings;

  setUpAll(() async {
    final generated = await generateFixture('cookie_parameters.yaml');
    warnings = generated.warnings;
    final message =
        await runGeneratedDriver(
              generated.files,
              'cookie_parameters_driver.dart',
              folder: '',
            )
            as List;
    requests = [
      for (final r in message.cast<Map>()) Map<String, Object?>.from(r),
    ];
  });

  Object? cookie(int i) => requests[i]['Cookie'];

  test('cookie parameters are generated without warnings', () {
    expect(warnings.where((w) => !w.contains('non-200')), isEmpty);
  });

  test('with no cookie to send there is no Cookie header', () {
    expect(requests[0], {'target': '/cookies'});
    expect(requests[12], {'target': '/cookies'});
  });

  test('primitives are one name=value pair', () {
    expect(cookie(1), 'flag=true');
    expect(cookie(3), 'kind=b; since=2026-01-02T00%3A00%3A00.000Z');
  });

  test('a value cannot break or add a cookie', () {
    expect(cookie(2), 'text=a%3B%20b%3Dc%2C%20%22d%22%20%C3%A9%25');
  });

  test('arrays, exploded or not', () {
    expect(cookie(4), 'ids=3; ids=4');
    expect(cookie(5), 'csv=3,a%2Cb%3Bc');
  });

  test('objects, exploded or not', () {
    expect(cookie(6), 'min=1; name=x');
    expect(cookie(7), 'packed=min,1,name,x');
    expect(cookie(8), 'a%3Bb%3Dc=v%3Bw');
  });

  test('a JSON content is encoded', () {
    expect(cookie(9), 'json=%7B%22min%22%3A1%2C%22name%22%3A%22x%22%7D');
  });

  test('a union is sent as the type it holds', () {
    expect(cookie(10), 'either=one%20two');
    expect(cookie(11), 'either=1; either=2');
  });

  test('all cookies share one header, next to the other headers', () {
    expect(requests[13], {
      'target': '/cookies',
      'Cookie': 'flag=false; text=t',
      'X-Trace': 'trace',
    });
  });

  test('the headers argument wins, whatever its case', () {
    expect(cookie(14), 'mine=1');
    expect(
      requests[15].entries
          .where((e) => e.key.toLowerCase() == 'cookie')
          .map((e) => e.value),
      ['lower=1'],
    );
  });

  test('path-level, referenced and same-named parameters', () {
    expect(requests[16], {'target': '/session/p', 'Cookie': 'session=s%201'});
    expect(cookie(17), 'session=s; id=7');
  });
}

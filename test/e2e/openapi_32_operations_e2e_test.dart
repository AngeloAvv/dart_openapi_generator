import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// Runs the code generated from `openapi_32_operations.yaml` against a
/// recording Dio adapter (see `driver/openapi_32_driver.dart`) and checks what
/// the 3.2 operations and `querystring` parameters put on the wire.
void main() {
  late List<String> requests;

  setUpAll(() async {
    final generated = await generateFixture('openapi_32_operations.yaml');
    requests = List<String>.from(
      await runGeneratedDriver(
            generated.files,
            'openapi_32_driver.dart',
            folder: '',
          )
          as List,
    );
  });

  test('QUERY sends its body and types its response', () {
    expect(requests.take(3), ['QUERY /docs ', '{"q":"dart"}', '2']);
  });

  test('an additional operation is sent with its method', () {
    expect(requests[3], 'COPY /docs ');
  });

  // A known limitation: `dart:io` upper-cases the method of every request.
  test('a mixed-case method reaches the server in upper case', () {
    expect(requests.last, 'PROPFIND /docs HTTP/1.1');
  });

  test('a form querystring repeats arrays and sends objects as JSON', () {
    expect(
      requests[4],
      'GET /search a=x+y%26z&colors=red&colors=dark-blue'
      '&nested=%7B%22k%22%3A1%7D',
    );
    expect(requests[5], 'GET /search-inline a=b+c&b=1');
  });

  test('a JSON or text querystring is percent-encoded as a whole', () {
    expect(requests[6], 'GET /search-json %7B%22a%22%3A%22x%20y%22%7D');
    expect(requests[7], 'GET /search-text a%20b%26c');
  });

  test('an absent querystring sends none', () {
    expect(requests[8], 'GET /search ');
  });

  test('an untyped form querystring takes a map or a string', () {
    expect(requests[9], 'GET /search-any a=b+c&n=1&n=2');
    expect(requests[10], 'GET /search-any x=1&y=2');
  });

  test('a QUERY operation does not take the name of a standard one', () {
    expect(requests[11], 'GET /clash-other ');
    expect(requests[12], 'GET /final-second ');
  });

  test('scanning and parsing give inline models the same names', () {
    expect(requests[13], 'POST /item ');
    expect(requests[14], '{"request":"on-hold"}');
  });

  test('a whole querystring does not suppress a Dio default', () {
    expect(requests[15], 'GET /search-text page&page=1');
  });

  test('paths sharing a Path Item keep their own names', () {
    expect(requests.sublist(16, 18), ['GET /mirror-a ', 'GET /mirror-b ']);
  });

  test('a 3.2 operation does not take a media type method name', () {
    expect(requests.sublist(18, 20), ['POST /upload ', 'QUERY /upload-query ']);
  });
}

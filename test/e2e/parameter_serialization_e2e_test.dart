import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// Runs the code generated from `parameter_serialization.yaml` against a
/// recording Dio adapter (see `driver/parameter_driver.dart`) and checks what
/// path, header and `allowReserved` parameters put on the wire.
void main() {
  late List<String> paths;
  late List<String> queries;
  late List<Map<String, Object?>> headers;
  late List<String> warnings;

  setUpAll(() async {
    final generated = await generateFixture('parameter_serialization.yaml');
    warnings = generated.warnings;
    final message =
        await runGeneratedDriver(
              generated.files,
              'parameter_driver.dart',
              folder: '',
            )
            as List;
    final pathCount = message[0] as int;
    final all = List<String>.from(message[1] as List);
    final allHeaders = (message[2] as List).cast<Map>();
    headers = [
      for (final h in allHeaders.skip(pathCount)) Map<String, Object?>.from(h),
    ];
    paths = all.take(pathCount).toList();
    queries = all.skip(pathCount + 2).toList();
  });

  group('path parameters', () {
    test('simple arrays and objects', () {
      expect(paths[0], '/simple-array/1,2');
      expect(paths[1], '/simple-array-explode/1,2');
      expect(paths[2], '/simple-object/min,1,name,x');
      expect(paths[3], '/simple-object-explode/min=1,name=x');
    });

    test('label', () {
      expect(paths[4], '/label-primitive/.5');
      expect(paths[5], '/label-array/.1,2');
      expect(paths[6], '/label-array-explode/.1.2');
      expect(paths[7], '/label-object/.min,1,name,x');
      expect(paths[8], '/label-object-explode/.min=1.name=x');
    });

    test('matrix', () {
      expect(paths[9], '/matrix-primitive/;id=5');
      expect(paths[10], '/matrix-array/;ids=1,2');
      expect(paths[11], '/matrix-array-explode/;ids=1;ids=2');
      expect(paths[12], '/matrix-object/;filter=min,1,name,x');
      expect(paths[13], '/matrix-object-explode/;min=1;name=x');
    });

    test('enum items are sent as their wire value', () {
      expect(paths[14], '/enum-array/a,b');
    });

    test('a style that does not apply to a path falls back to simple', () {
      expect(paths[15], '/invalid-style/5');
      expect(warnings, contains(contains('style "form" does not apply')));
    });
  });

  group('header parameters', () {
    test('only the required one is sent when nothing else is given', () {
      expect(headers[0], {'X-Flag': 'true'});
    });

    test('are typed and serialized with the simple style', () {
      expect(headers[1], {
        'X-Flag': 'false',
        'X-Count': '3',
        'X-Kind': 'b',
        'X-Ids': '1,2',
        'X-Alias-Ids': '3,4',
        'X-Token': '123e4567-e89b-12d3-a456-426614174000',
        'X-Amounts': '1.25,2.5',
        'X-Since': '2026-01-02T00:00:00.000Z',
        'X-Filter': 'min,1,name,x',
        'X-Filter-Explode': 'min=1,name=x',
        'X-Name': 'x y',
      });
    });
  });

  group('allowReserved', () {
    test('keeps reserved characters and encodes the rest', () {
      expect(queries[0], '/search?q=a/b?c=d%26e%5B0%5D@f%20%C3%A9%25&page=a/b');
    });

    test('applies to every item of an array', () {
      expect(queries[1], '/search?tags=a/b&tags=c:d&page=1&plain=a%2Fb');
    });

    test('joins a non exploded array with commas', () {
      expect(queries[2], '/search?csv=a/b,c:d&page=1');
    });

    test('applies to the properties of an object', () {
      expect(
        queries[3].substring('/search?'.length).split('&'),
        unorderedEquals(['name=x', 'min=1', 'page=1']),
      );
    });

    test('brackets a deepObject', () {
      expect(
        queries[4].substring('/search?'.length).split('&'),
        unorderedEquals(['deep%5Bname%5D=x', 'deep%5Bmin%5D=1', 'page=1']),
      );
    });

    test('preserves hashes as data and leaves consecutive slashes intact', () {
      expect(queries[5], '/search?q=a%23b//c&page=1');
    });

    test('encodes exploded and deep object property names', () {
      expect(
        queries[6],
        '/search?a%26b%3Dc=a/b&deep%5Ba%26b%3Dc%5D=a/b&page=1',
      );
    });

    test('overrides matching Dio defaults only for the current request', () {
      expect(queries[7], '/search?q=chosen/value&page=1&plain=base%2Fvalue');
      expect(queries[8], '/search?page=1&q=default&plain=base%2Fvalue');
    });
  });

  group('allowReserved with a query API key', () {
    test('the credential is sent once, with its own value', () {
      expect(queries[9], '/keyed?api_key=secret');
      expect(queries[13], '/keyed?q=x&path=y&api_key=secret');
    });

    test('a value cannot add a query pair', () {
      expect(queries[10], '/keyed?q=a%26admin=true&api_key=secret');
      expect(queries[11], '/keyed?path=a%26admin=true&api_key=secret');
    });

    test('a plus is encoded, the other reserved characters are kept', () {
      expect(queries[12], '/keyed?path=a%2Bb%20c/d?e=f&api_key=secret');
    });

    test('other pairs of the path are left as they were', () {
      // Dio itself re-encodes the malformed escapes of `bad%zz=%`.
      expect(queries[14], '/keyed?z=%2F&bad%25zz=%25&b=c%20d&api_key=secret');
      expect(queries[15], '/keyed?api_key=secret');
    });

    test('a fragment of the path is kept apart from its query', () {
      // Dio appends the query map after whatever the path ends with.
      expect(queries[17], '/keyed#frag&keep=1?api_key=secret');
    });

    test('a request that does not require the scheme is left alone', () {
      expect(queries[16], '/keyed?api_key=mine');
    });
  });
}

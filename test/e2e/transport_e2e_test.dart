import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// The layer between the generated services and the HTTP client (see
/// `driver/transport_driver.dart`).
void main() {
  late Map<String, Object?> result;

  setUpAll(() async {
    final message = await runDriver('transport_driver.dart', const [
      DriverFixture('multipart_files.yaml', ''),
    ]);
    result = Map<String, Object?>.from(message as Map);
  });

  test('only the transport of Dio imports it', () async {
    for (final fixture in ['multipart_files.yaml', 'streams.yaml']) {
      final files = (await generateFixture(fixture)).files;
      expect(
        [
          for (final MapEntry(:key, :value) in files.entries)
            if (value.contains('package:dio') || value.contains('dio_.')) key,
        ],
        ['dio_transport.dart'],
      );
    }
  });

  test('a service works with any transport', () {
    expect(result['canned'], 'canned ApiMultipartBody');
  });

  test('an interceptor of Dio sees structured values', () {
    expect(result['native'], [
      '[a, b,c] csv',
      'x y',
      'true n',
      '[]',
      'https://api.test/v1/things?raw=a/b&q=x+y&tags=a,b%2Cc',
    ]);
  });

  test('an interceptor can send a multipart request again', () {
    expect(result['retry'], ['refreshed', 2, true, true]);
  });

  test('the first interceptor is the outermost', () {
    expect(result['order'], '>a >b <b <a');
  });

  test('an interceptor can answer without sending the request', () {
    expect(result['answered'], isTrue);
  });

  test('what an interceptor throws is an ApiTransportException', () {
    expect(result['thrown'], 'unknown boom GET canned:/x');
  });

  test('an error of the transport itself is not wrapped', () {
    expect(result['inner'], 'ArgumentError');
  });

  test('a token cancels a request in any phase, once', () {
    expect(result['cancelledWaiting'], 'cancelled enough GET canned:/x');
    expect(result['cancelledBefore'], startsWith('cancelled dio'));
    expect(
      result['cancelledFlying'],
      'cancelled dio GET https://api.test/v1/x',
    );
  });

  test('a header and a query parameter replace the ones of that name', () {
    expect(result['changed'], '{b: c, Authorization: new} /x?a=1 {key: k}');
  });

  test('a form made from a map has the fields Dio would give it', () {
    expect(result['fields'], result['dioFields']);
    expect(result['files'], ['file']);
  });

  test('the text of a part is in its charset', () {
    expect(result['text'], [
      'text/csv; charset=utf-8 [195, 169] 2',
      'text/csv; charset=iso-8859-1; header=present [233] 1',
      'text/csv; charset=utf-8 [195, 169] 2',
    ]);
  });
}

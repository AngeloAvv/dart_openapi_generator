import 'dart:convert';

import 'package:test/test.dart';

import '../support/e2e.dart';

/// Runs the code generated from `content_parameters.yaml` against a recording
/// Dio adapter (see `driver/content_driver.dart`) and checks what a parameter
/// described by `content` puts on the wire.
void main() {
  late List<List<String>> requests;

  setUpAll(() async {
    final message = await runDriver('content_driver.dart', const [
      DriverFixture('content_parameters.yaml', ''),
    ]);
    requests = [for (final r in message as List) List<String>.from(r as List)];
  });

  const filter = {'name': 'a&b', 'min': 1};

  test('a JSON object is sent as url-encoded JSON', () {
    final uri = Uri.parse(requests[0][0]);
    expect(jsonDecode(uri.queryParameters['filter']!), filter);
    expect(uri.query, contains('filter=%7B%22'));
    expect(uri.query, isNot(contains('a&b')));
    expect(uri.queryParameters.containsKey('optionalFilter'), isFalse);
  });

  test('arrays, dates and text follow their media type', () {
    final query = Uri.parse(requests[1][0]).queryParameters;
    expect(query['ids'], '[1,2]');
    expect(query['since'], '"2026-01-02T00:00:00.000Z"');
    expect(query['note'], 'hi');
  });

  test('path and header parameters are encoded as JSON', () {
    final segment = Uri.parse(requests[2][0]).pathSegments.last;
    expect(jsonDecode(segment), filter);
    expect(jsonDecode(requests[2][1]), filter);
  });
}

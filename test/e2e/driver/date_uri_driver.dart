// Driver of test/e2e/date_uri_formats_e2e_test.dart. Not analyzed in place: the
// test copies it next to the code generated from `date_uri_formats.yaml` (once
// with `date_type: date_time` in `dt/`, once with `date_type: string` in
// `str/`), then runs it in its own isolate. It calls the generated clients
// through a Dio whose adapter records what goes on the wire.
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'dt/generated.dart' as dt;
import 'str/generated.dart' as str;

class _RecordingAdapter implements HttpClientAdapter {
  final requests = <Map<String, Object?>>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final body = BytesBuilder();
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        body.add(chunk);
      }
    }
    requests.add({
      'path': options.uri.path,
      'query': {...options.uri.queryParameters},
      'body': utf8.decode(body.takeBytes()),
    });
    return ResponseBody.fromString(
      jsonEncode(_event),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

const _event = {
  'day': '2024-03-09',
  'link': 'https://example.com/a?b=c',
  'alternate': '/relative/path',
  'at': '2024-03-09T10:30:00.000Z',
  'birthday': '1815-12-10',
  'holidays': ['2024-12-25', '2025-01-01'],
  'mirrors': ['https://example.com/m1', 'https://example.org/m2'],
};

Future<void> main(List<String> args, SendPort port) async {
  final adapter = _RecordingAdapter();
  final dio = Dio(BaseOptions(baseUrl: 'https://api.test'))
    ..httpClientAdapter = adapter;
  final results = <String, Object?>{};

  // date_type: date_time
  final client = dt.ApiClient(transport: dt.DioTransport(dio));
  final event = await client.events.getEvent(
    DateTime.utc(2024, 3, 9),
    since: DateTime.utc(2024, 1, 2),
    callback: Uri.parse('https://example.com/cb'),
  );
  results['dt day'] = event.day.toIso8601String();
  results['dt day utc'] = event.day.isUtc;
  results['dt link'] = event.link.toString();
  results['dt link host'] = event.link.host;
  results['dt alternate'] = event.alternate?.path;
  results['dt at'] = event.at?.toIso8601String();
  results['dt birthday'] = event.birthday?.toIso8601String();
  results['dt holidays'] =
      event.holidays?.map((d) => d.toIso8601String()).toList();
  results['dt mirrors'] = event.mirrors?.map((u) => u.host).toList();
  final moment = dt.Moment.fromJson('2024-05-01');
  results['dt moment'] = moment.runtimeType.toString();
  results['dt moment json'] = moment.toJson();

  await client.events.createEvent(event);
  results['dt json'] = jsonDecode(adapter.requests.last['body'] as String);
  results['dt equal'] = dt.Event.fromJson(event.toJson()) == event;

  // date_type: string
  final strClient = str.ApiClient(transport: str.DioTransport(dio));
  final strEvent = await strClient.events.getEvent(
    '2024-03-09',
    since: '2024-01-02',
    callback: Uri.parse('https://example.com/cb'),
  );
  results['str day'] = strEvent.day;
  results['str holidays'] = strEvent.holidays;
  results['str birthday'] = strEvent.birthday;
  results['str link host'] = strEvent.link.host;
  results['str at'] = strEvent.at?.toIso8601String();
  await strClient.events.createEvent(strEvent);
  results['str json'] = jsonDecode(adapter.requests.last['body'] as String);

  results['requests'] =
      adapter.requests
          .where((r) => (r['path'] as String).startsWith('/events/'))
          .toList();

  port.send(results);
}

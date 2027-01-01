// Driver of test/e2e/content_parameters_e2e_test.dart. Copied next to the
// generated code and run in its own isolate: it calls the generated client
// through a Dio whose adapter records the URL and headers of every request.
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'generated.dart';

class _RecordingAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString('', 204);
  }

  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final adapter = _RecordingAdapter();
  final dio = Dio(BaseOptions(baseUrl: 'https://api.test'))
    ..httpClientAdapter = adapter;
  final api = ApiClient(transport: DioTransport(dio));
  const filter = Filter(name: 'a&b', min: 1);

  await api.search.search(filter: filter);
  await api.search.search(
    filter: filter,
    ids: [1, 2],
    since: DateTime.utc(2026, 1, 2),
    note: 'hi',
  );
  await api.search.getItem(filter, xFilter: filter);

  port.send([
    for (final r in adapter.requests)
      [r.uri.toString(), '${r.headers['X-Filter']}'],
  ]);
}

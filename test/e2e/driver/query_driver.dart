// Driver of test/e2e/query_parameter_styles_e2e_test.dart. Copied next to the
// generated code and run in its own isolate: it calls the generated client
// through a Dio whose adapter records the raw query string of every request.
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'generated.dart';

class _RecordingAdapter implements HttpClientAdapter {
  final queries = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    queries.add(options.uri.query);
    return ResponseBody.fromString('', 204);
  }

  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final adapter = _RecordingAdapter();
  final dio = Dio(BaseOptions(baseUrl: 'https://api.test'))
    ..httpClientAdapter = adapter;
  final api = ApiClient(dio: dio);
  const filter = Filter(name: 'x', min: 1);

  await api.items.listItems(page: 1, ids: [1, 2]);
  await api.items.listItems(page: 1, csvIds: [1, 2]);
  await api.items.listItems(page: 1, ssv: ['a', 'b']);
  await api.items.listItems(page: 1, tags: ['a', 'b']);
  await api.items.listItems(page: 1, kinds: [Kind.a, Kind.b]);
  await api.items.listItems(page: 1, since: [DateTime.utc(2026, 1, 2)]);
  await api.items.listItems(page: 1, filter: filter);
  await api.items.listItems(page: 1, filter: const Filter(name: 'x'));
  await api.items.listItems(page: 1, csvFilter: filter);
  await api.items.listItems(page: 1, deep: filter);
  await api.items.listItems(page: 1);

  port.send(adapter.queries);
}

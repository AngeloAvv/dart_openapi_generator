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
  final api = ApiClient(transport: DioTransport(dio));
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
  await api.items.listItems(page: 1, simpleIds: [1, 2]);
  await api.items.listItems(page: 1, maybeIds: [1, null, 3]);
  await api.items.listItems(page: 1, maybeKinds: [Kind.a, null]);
  await api.items.listItems(page: 1, code: Code.fromJson(7));
  await api.items.listItems(page: 1, shape: Shape.fromJson({'side': 3}));
  await api.items.listItems(page: 1, maybeKind: Kind.b);
  await api.items.listItems(page: 1, deepKind: Kind.a);

  // A Dio configured with another list format still gets an exploded array.
  final csvAdapter = _RecordingAdapter();
  final csvDio = Dio(
    BaseOptions(baseUrl: 'https://api.test', listFormat: ListFormat.csv),
  )..httpClientAdapter = csvAdapter;
  await ApiClient(
    transport: DioTransport(csvDio),
  ).items.listItems(page: 1, ids: [1, 2]);

  port.send([...adapter.queries, ...csvAdapter.queries]);
}

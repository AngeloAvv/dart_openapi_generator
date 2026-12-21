// Driver of test/e2e/openapi_32_operations_e2e_test.dart. Copied next to the
// generated code and run in its own isolate: it calls the generated client
// through a Dio whose adapter records every request.
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'generated.dart';

class _RecordingAdapter implements HttpClientAdapter {
  final requests = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add('${options.method} ${options.uri.path} ${options.uri.query}');
    if (options.method != 'QUERY') return ResponseBody.fromString('', 204);
    requests.add(jsonEncode(options.data));
    return ResponseBody.fromString(
      '{"n": 2}',
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final adapter = _RecordingAdapter();
  final dio = Dio(BaseOptions(baseUrl: 'https://api.test'))
    ..httpClientAdapter = adapter;
  final api = ApiClient(dio: dio).default_;
  final filter = Filter(
    a: 'x y&z',
    colors: const [Color.red, Color.darkBlue],
    nested: const {'k': 1},
  );

  final found = await api.queryDocs(body: const QueryDocsRequest(q: 'dart'));
  adapter.requests.add('${found.n}');
  await api.copyDoc();
  await api.search(qs: filter);
  await api.searchInline(qs: {'a': 'b c', 'b': 1});
  await api.searchJson(qs: Filter(a: 'x y'));
  await api.searchText(qs: 'a b&c');
  await api.search();

  port.send(adapter.requests);
}

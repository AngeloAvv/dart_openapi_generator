// Driver of test/e2e/openapi_32_operations_e2e_test.dart. Copied next to the
// generated code and run in its own isolate: it calls the generated client
// through a Dio whose adapter records every request.
import 'dart:convert';
import 'dart:io';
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
  final api = ApiClient(transport: DioTransport(dio)).default_;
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
  await api.searchAny(
    qs: {
      'a': 'b c',
      'n': [1, 2],
    },
  );
  await api.searchAny(qs: 'x=1&y=2');
  await api.clashItem();
  await api.findItem2();
  await api.getItem(body: const GetItemRequest(x: 'y'));
  adapter.requests.add(
    jsonEncode(GetItem.fromJson(const {'request': 'on-hold'}).toJson()),
  );
  final defaulted = Dio(
    BaseOptions(baseUrl: 'https://api.test', queryParameters: {'page': 1}),
  )..httpClientAdapter = adapter;
  await ApiClient(
    transport: DioTransport(defaulted),
  ).default_.searchText(qs: 'page');
  await api.getMirrorA();
  await api.getMirrorB();
  await api.uploadForm(body: const UploadFormRequest(x: 'y'));
  await api.uploadForm2();

  // Through the default adapter and a raw socket, to read the method as it
  // arrives.
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((socket) async {
    final request =
        await socket.cast<List<int>>().transform(latin1.decoder).first;
    adapter.requests.add(request.split('\r\n').first);
    socket.write('HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n');
    await socket.close();
  });
  final wire = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:${server.port}'));
  await ApiClient(transport: DioTransport(wire)).default_.propfindDocs();
  wire.close();
  await server.close();

  port.send(adapter.requests);
}

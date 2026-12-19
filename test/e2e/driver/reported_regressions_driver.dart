import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'generated/generated.dart';

class _Adapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final (body, status) = switch (options.method) {
      'QUERY' => (
        '{"owner":null,"choice":7,"kind":"document","tuple":["a",2],"items":[null,false]}',
        202,
      ),
      'COPY' => ('[{"id":7}]', 200),
      _ => ('{"hits":["2026-01-02T00:00:00Z"]}', 200),
    };
    return ResponseBody.fromString(
      body,
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final adapter = _Adapter();
  final dio = Dio(BaseOptions(baseUrl: 'https://api.test'))
    ..httpClientAdapter = adapter;
  final docs = ApiClient(dio: dio).docs;
  final query = await docs.queryDocs(const QueryDocsRequest(text: 'a'));
  final copies = await docs.copyDocs();
  final dates = await docs.search(qs: {'text': 'a&b'});
  port.send([
    query.owner?.id,
    jsonEncode(query.toJson()),
    copies.single.id,
    dates['hits']!.single.toIso8601String(),
    adapter.requests.map((request) => request.method).toList(),
    adapter.requests.first.data,
    {...adapter.requests.last.uri.queryParameters},
  ]);
}

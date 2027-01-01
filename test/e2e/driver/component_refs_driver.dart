// Driver of test/e2e/component_refs_e2e_test.dart. Not analyzed in place: the
// test copies it next to the code generated from `component_refs.yaml`, then
// runs it in its own isolate. It calls the operations declared through
// `$ref` and reports what went on the wire.
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'generated/generated.dart';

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
      'method': options.method,
      'path': options.uri.path,
      'body': utf8.decode(body.takeBytes()),
    });
    if (options.method == 'GET') return ResponseBody.fromString('', 204);
    return ResponseBody.fromString(
      jsonEncode({'id': 'created'}),
      201,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final adapter = _RecordingAdapter();
  final dio = Dio(BaseOptions(baseUrl: 'https://api.example.com'))
    ..httpClientAdapter = adapter;
  final client = ApiClient(transport: DioTransport(dio));

  final created = await client.items.createItem(const Item(id: 'a'));
  final latest = await client.items.createLatestItem(const Item(id: 'b'));
  await client.health.getHealth();

  port.send({
    'created': created.id,
    'latest': latest.id,
    'requests': adapter.requests,
  });
}

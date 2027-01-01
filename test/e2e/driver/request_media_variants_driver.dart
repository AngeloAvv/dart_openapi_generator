// Driver of test/e2e/request_media_variants_e2e_test.dart. Not analyzed in
// place: the test copies it next to the code generated from
// `request_media_variants.yaml`, then runs it in its own isolate. It calls
// every request media type of one operation and reports what went on the wire.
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
      'path': options.uri.path,
      'contentType': options.headers[Headers.contentTypeHeader],
      'body': utf8.decode(body.takeBytes(), allowMalformed: true),
    });
    return ResponseBody.fromString(
      options.uri.path == '/items' ? jsonEncode({'name': 'created'}) : '',
      options.uri.path == '/items' ? 201 : 204,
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
  final items = ApiClient(transport: DioTransport(dio)).items;

  final json = await items.createItem(const Item(name: 'a', count: 1));
  await items.createItemForm(const Item(name: 'b', count: 2));
  await items.createItemMultipart(
    ItemUpload(
      name: 'c',
      file: ApiMultipartFile.fromBytes([104, 105], filename: 'c.txt'),
    ),
  );
  await items.createItemOctetStream(
    Uint8List.fromList([1, 2, 3]),
    contentType: 'application/octet-stream',
  );
  await items.createNote(body: CreateNoteRequest(text: 'x'));
  await items.createNoteForm(
    body: CreateNoteFormRequest(text: 'y', pinned: true),
  );

  port.send({'created': json.name, 'requests': adapter.requests});
}

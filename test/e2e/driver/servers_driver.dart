// Driver of test/e2e/servers_e2e_test.dart. Not analyzed in place: the test
// copies it next to the code generated from `servers.yaml`, then runs it in
// its own isolate. It calls the generated client through a Dio whose adapter
// records the URL of every request, and sends the recording back.
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'generated/generated.dart';

class _RecordingAdapter implements HttpClientAdapter {
  final urls = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    urls.add(options.uri.toString());
    return ResponseBody.fromString('', 204);
  }

  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final adapter = _RecordingAdapter();
  final dio = Dio()..httpClientAdapter = adapter;
  final client = ApiClient(transport: DioTransport(dio));
  await client.default_.ping();
  await client.default_.listFiles();
  await client.default_.listReports();

  port.send({
    'urls': adapter.urls,
    'servers': ApiClient.servers,
    'server0 default': ApiClient.server0(),
    'server0 us': ApiClient.server0(
      region: ApiClientServer0Region.us,
      port: '8443',
    ),
  });
}

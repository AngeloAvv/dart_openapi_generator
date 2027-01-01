// Driver of test/e2e/operation_security_e2e_test.dart. Not analyzed in place:
// the test copies it next to the code generated from operation_security.yaml,
// then runs it in its own isolate. It installs every auth interceptor on one
// client, calls each operation, and sends the credentials each request
// carried back to the test.
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'generated/generated.dart';

/// Records the credentials of every request and answers `204`.
class _RecordingAdapter implements HttpClientAdapter {
  final Map<String, Object?> seen = {};

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    seen[options.path] = {
      'authorization': options.headers['Authorization'],
      'apiKey': options.headers['X-Api-Key'],
    };
    return ResponseBody.fromString('', 204);
  }

  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final adapter = _RecordingAdapter();
  final client = ApiClient(
    transport: DioTransport(
      Dio(BaseOptions(baseUrl: 'https://api.test'))
        ..httpClientAdapter = adapter,
    ),
    interceptors: [
      ApiClient.bearerAuth('tok'),
      ApiClient.apiKeyAuth('key'),
      ApiClient.basicAuth('user', 'pass'),
    ],
  );

  await client.auth.login();
  await client.auth.getMe();
  await client.auth.getReports();
  await client.auth.getAudit();
  await client.auth.getFeed();
  await client.auth.getLegacy();

  port.send(adapter.seen);
}

// Driver of test/e2e/enum_types_e2e_test.dart. Not analyzed in place: the test
// copies it next to the code generated from `enum_types.yaml`, then runs it in
// its own isolate. It decodes JSON numbers and booleans through the generated
// enums and reports what came out.
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'generated/generated.dart';

/// Records the bytes and the Content-Type of every request it receives.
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
      'body': utf8.decode(body.takeBytes()),
    });
    return ResponseBody.fromString('', 204);
  }

  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final results = <String, Object?>{};

  final task = Task.fromJson(
    jsonDecode(
          '{"rank": 2, "priority": 2, "level": 1, "flag": true, "ratio": 1, "retries": 5, '
          '"code": 2, "nothing": null}',
        )
        as Map<String, dynamic>,
  );
  results['rank'] = task.rank.name;
  results['priority'] = task.priority?.name;
  results['level'] = task.level?.name;
  results['flag'] = task.flag?.name;
  results['ratio'] = task.ratio?.name;
  results['retries'] = task.retries?.name;
  results['code'] = task.code?.name;
  results['code json'] = task.toJson()['code'];

  final json = task.toJson();
  results['json'] = jsonEncode(json);
  results['priority json'] = json['priority'];

  final sparse = Task.fromJson({
    'rank': 1,
    'priority': 1,
    'flag': false,
    'ratio': 0.5,
  });
  results['absent level'] = sparse.level;
  results['sparse json'] = jsonEncode(sparse.toJson());

  try {
    Priority.fromJson(9);
  } on ArgumentError catch (e) {
    results['unknown'] = e.message;
  }

  // A null-only request body is sent as the JSON literal `null`.
  final adapter = _RecordingAdapter();
  final api =
      ApiClient(
        transport: DioTransport(
          Dio(BaseOptions(baseUrl: 'https://api.example.com'))
            ..httpClientAdapter = adapter,
        ),
      ).default_;
  await api.clearNothing();
  await api.resetNil();
  results['requests'] = adapter.requests;

  port.send(results);
}

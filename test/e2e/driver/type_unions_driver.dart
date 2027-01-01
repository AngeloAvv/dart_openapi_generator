// Driver of test/e2e/type_unions_e2e_test.dart: records what the client sends
// for parameters and bodies typed by a `type` array.
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'generated/generated.dart';

class _RecordingAdapter implements HttpClientAdapter {
  final targets = <String>[];
  final bodies = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    targets.add(options.uri.toString().replaceFirst('https://api.test', ''));
    if (requestStream != null) {
      bodies.add(
        utf8.decode([...await requestStream.expand((c) => c).toList()]),
      );
    }
    return ResponseBody.fromString('', 204);
  }

  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final adapter = _RecordingAdapter();
  final dio = Dio(BaseOptions(baseUrl: 'https://api.test'))
    ..httpClientAdapter = adapter;
  final api = ApiClient(transport: DioTransport(dio)).default_;

  await api.getFile(['a', 'b/c']);
  await api.getFile('a/b', wrapped: 3);
  await api.getTag({'a': 'x', 'b': 2});
  await api.getTag('x');
  await api.postBatch([
    const PostBatchRequestItemString('a'),
    const PostBatchRequestItemInt(1),
  ]);
  final day = DateTime.utc(2026, 1, 2);
  await api.getSince([day], ids: ['a', 'b'], raw: ['c', 'd'], days: [day]);
  await api.getSince('x', ids: 'a', raw: 'c');
  await api.getMixed(
    day,
    filter: {'a': 'x'},
    deep: {'a': 'x'},
    raw: {'b': 'y'},
    since: day,
    either: [1],
  );
  await api.getMixed(1, filter: 'f', deep: 'd', raw: 'r', either: [day]);

  await api.getDeep(
    ids: [day],
    grid: [
      [day],
    ],
    json: [1],
  );
  await api.search(q: {'a': 'b c'});
  await api.search(q: 'x=1');

  await api.getNested(
    mix: [
      [1],
    ],
    json: [day],
  );

  await api.getItems([day, 1], ids: [day, 1], raw: [day], json: [day, 1]);

  await api.postDates([
    PostDatesRequestItemDateTime(day),
    const PostDatesRequestItemInt(1),
  ]);

  bool rejects(Map<String, dynamic> json) {
    try {
      Strict.fromJson(json);
      return false;
    } catch (_) {
      return true;
    }
  }

  port.send({
    'targets': adapter.targets,
    'bodies': adapter.bodies,
    'nullValue': rejects({'value': null, 'code': 1}),
    'nullCode': rejects({'value': 'a', 'code': null}),
    'valid': rejects({'value': 'a', 'code': 1}),
    'aliased': jsonEncode(
      Aliased.fromJson({'value': null, 'wrapped': null, 'deep': null}).toJson(),
    ),
    'loose': Loose.fromJson({'value': null}).value,
  });
}

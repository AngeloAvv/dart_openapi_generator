// Driver of test/e2e/cookie_parameters_e2e_test.dart. Copied next to the
// generated code and run in its own isolate: it calls the generated client
// through a Dio whose adapter records the request target and headers.
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'generated.dart';

class _RecordingAdapter implements HttpClientAdapter {
  final requests = <Map<String, Object?>>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add({
      'target': options.uri.toString().replaceFirst('https://api.test', ''),
      for (final e in options.headers.entries)
        if (const {'cookie', 'x-trace'}.contains(e.key.toLowerCase()))
          e.key: e.value,
    });
    return ResponseBody.fromString('', 204);
  }

  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final adapter = _RecordingAdapter();
  final dio = Dio(BaseOptions(baseUrl: 'https://api.test'))
    ..httpClientAdapter = adapter;
  final items = ApiClient(transport: DioTransport(dio)).items;
  const filter = Filter(name: 'x', min: 1);

  await items.cookies();
  await items.cookies(flag: true);
  await items.cookies(text: 'a; b=c, "d" é%');
  await items.cookies(kind: Kind.b, since: DateTime.utc(2026, 1, 2));
  await items.cookies(ids: [3, 4]);
  await items.cookies(csv: ['3', 'a,b;c']);
  await items.cookies(filter: filter);
  await items.cookies(packed: filter);
  await items.cookies(filter: const Filter(aBC: 'v;w'));
  await items.cookies(json: filter);
  await items.cookies(either: 'one two');
  await items.cookies(either: ['1', '2']);
  await items.cookies(ids: []);
  await items.cookies(flag: false, text: 't', xTrace: 'trace');
  await items.cookies(text: 't', headers: {'Cookie': 'mine=1'});
  await items.cookies(text: 't', headers: {'cookie': 'lower=1'});
  await items.getSession('p', session: 's 1');
  await items.getSession('p', session: 's', id2: 7);

  port.send(adapter.requests);
}

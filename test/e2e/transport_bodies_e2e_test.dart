import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

void main() {
  late List<Object?> result;

  setUpAll(() async {
    final generated = await generateFixture('transport_bodies.yaml');
    result =
        await runGeneratedSource(generated.files, r"""
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'generated/generated.dart';

class _Adapter implements HttpClientAdapter {
  String? sent;
  int status = 204;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bytes = BytesBuilder();
    await requestStream?.forEach(bytes.add);
    sent = utf8.decode(bytes.takeBytes());
    return ResponseBody.fromString(
      status == 204 ? '' : '{"id":"1","reason":"gone"}',
      status,
      headers: {
        'content-type': ['application/json'],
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
  final items = ApiClient(transport: DioTransport(dio)).items;
  final result = <Object?>[];

  await items.search();
  result.add(adapter.sent);
  await items.search(body: SearchRequest(note: null, tags: ['a', 'b']));
  result.add(adapter.sent);
  await items.search(body: SearchRequest(note: 'n', tags: ['a']));
  result.add(adapter.sent);

  await items.sendNumbers();
  result.add(adapter.sent);
  await items.sendNumbers(body: Uint8List.fromList([1, 2]));
  result.add(adapter.sent);

  for (final type in [ResponseType.plain, ResponseType.bytes]) {
    dio.interceptors
      ..clear()
      ..add(InterceptorsWrapper(onRequest: (options, handler) {
        options.responseType = type;
        handler.next(options);
      }));
    adapter.status = 200;
    result.add((await items.getReport() as GetReportResponse).id);
    adapter.status = 404;
    for (final call in [items.getReport, items.getReportWithResponse]) {
      try {
        await call();
      } on GetReport404Exception catch (e) {
        result.add(e.body.reason);
      }
    }
  }
  port.send(result);
}
""")
            as List<Object?>;
  });

  test('an optional form leaves its null fields out', () {
    expect(result.sublist(0, 3), ['', 'tags=a%2Cb', 'note=n&tags=a']);
  });

  test('a Uint8List given for an array of integers is sent as JSON', () {
    expect(result.sublist(3, 5), ['', '[1,2]']);
  });

  test('JSON that an interceptor of Dio had delivered raw is decoded', () {
    expect(result.sublist(5), ['1', 'gone', 'gone', '1', 'gone', 'gone']);
  });
}

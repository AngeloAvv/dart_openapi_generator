// Driver of test/e2e/parameter_serialization_e2e_test.dart. Copied next to the
// generated code and run in its own isolate: it calls the generated client
// through a Dio whose adapter records the request target and headers.
import 'dart:isolate';
import 'dart:typed_data';

import 'package:decimal/decimal.dart';
import 'package:dio/dio.dart';
import 'package:uuid/uuid_value.dart';

import 'generated.dart';

class _RecordingAdapter implements HttpClientAdapter {
  final targets = <String>[];
  final headers = <Map<String, Object?>>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    targets.add(options.uri.toString().replaceFirst('https://api.test', ''));
    headers.add({
      for (final e in options.headers.entries)
        if (e.key.toLowerCase().startsWith('x-')) e.key: e.value,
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

  await items.simpleArray([1, 2]);
  await items.simpleArrayExplode([1, 2]);
  await items.simpleObject(filter);
  await items.simpleObjectExplode(filter);
  await items.labelPrimitive(5);
  await items.labelArray([1, 2]);
  await items.labelArrayExplode([1, 2]);
  await items.labelObject(filter);
  await items.labelObjectExplode(filter);
  await items.matrixPrimitive(5);
  await items.matrixArray([1, 2]);
  await items.matrixArrayExplode([1, 2]);
  await items.matrixObject(filter);
  await items.matrixObjectExplode(filter);
  await items.enumArray([Kind.a, Kind.b]);
  await items.invalidStyle(5);
  final pathCount = adapter.targets.length;

  await items.headers(xFlag: true);
  await items.headers(
    xFlag: false,
    xCount: 3,
    xKind: Kind.b,
    xIds: [1, 2],
    xAliasIds: [3, 4],
    xToken: UuidValue.fromString('123e4567-e89b-12d3-a456-426614174000'),
    xAmounts: [Decimal.parse('1.25'), Decimal.parse('2.5')],
    xSince: DateTime.utc(2026, 1, 2),
    xFilter: filter,
    xFilterExplode: filter,
    xName: 'x y',
  );

  await items.search(page: 'a/b', q: 'a/b?c=d&e[0]@f é%');
  await items.search(page: '1', tags: ['a/b', 'c:d'], plain: 'a/b');
  await items.search(page: '1', csv: ['a/b', 'c:d']);
  await items.search(page: '1', filter: filter);
  await items.search(page: '1', deep: filter);

  await items.search(page: '1', q: 'a#b//c');
  const specialKey = Filter(aBC: 'a/b');
  await items.search(page: '1', filter: specialKey, deep: specialKey);

  dio.options.queryParameters.addAll({'q': 'default', 'plain': 'base/value'});
  dio.options.listFormat = ListFormat.csv;
  await items.search(page: '1', q: 'chosen/value');
  await items.search(page: '1');

  dio.options.queryParameters.clear();
  final auth = ApiClient.apiKeyQueryAuth('secret', paramName: 'api_key');
  final authorized =
      ApiClient(transport: DioTransport(dio), interceptors: [auth]).items;
  await authorized.keyed(filter: const KeyFilter(apiKey: 'other'));
  await authorized.keyed(filter: const KeyFilter(q: 'a&admin=true'));
  await authorized.keyed(path: 'a&admin=true');
  await authorized.keyed(path: 'a+b c/d?e=f');
  await authorized.keyed(
    filter: const KeyFilter(apiKey: 'other', q: 'x'),
    path: 'y',
  );
  // A hand-written request: the interceptor must keep the other pairs as they
  // are, and not throw on a malformed escape.
  final transport = ApiTransport.intercepted(DioTransport(dio), [auth]);
  Future<void> send(String path, {bool isKeyed = true}) => transport.send(
    ApiRequest(
      method: 'GET',
      path: path,
      extra: {
        if (isKeyed)
          'security': [
            {'key': <String>[]},
          ],
      },
    ),
  );
  await send('/keyed?z=%2f&api%5Fkey=1&&bad%zz=%&api_key&b=c%20d');
  await send('/keyed?api_key=1&api_key=2');
  await send('/keyed?api_key=mine', isKeyed: false);
  await send('/keyed?api_key=old#frag&keep=1');
  await send('/keyed#frag');

  port.send([pathCount, adapter.targets, adapter.headers]);
}

// Driver of test/e2e/ref_siblings_e2e_test.dart. Not analyzed in place: the
// test copies it next to the code generated from `issue_38_parameters.json`,
// then runs it in its own isolate.
import 'dart:isolate';
import 'dart:typed_data';

import 'package:decimal/decimal.dart';
import 'package:dio/dio.dart';

import 'generated/generated.dart';

final class _Capture implements HttpClientAdapter {
  late RequestOptions request;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    request = options;
    return ResponseBody.fromString('', 200);
  }

  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final capture = _Capture();
  final dio = Dio(BaseOptions(baseUrl: 'http://localhost'))
    ..httpClientAdapter = capture;
  final api = ApiClient(transport: DioTransport(dio)).default_;
  Map<String, Object?> sent() => {
    'url': capture.request.uri.toString(),
    'headers': {
      for (final MapEntry(:key, :value) in capture.request.headers.entries)
        if (key.startsWith('X-')) key: '$value',
    },
  };

  await api.getItems(
    '1',
    color: null,
    when_: null,
    day: null,
    money: null,
    ids: null,
    filter: null,
    deep: null,
    colors: [Color.red],
    raw: null,
    json: null,
    price: null,
    plain: Color.red,
    xColor: null,
    xText: null,
    xWhen: null,
    xIds: null,
  );
  final empty = sent();
  await api.getItems(
    '1',
    color: Color.green,
    when_: DateTime.utc(2020),
    day: DateTime.utc(2020, 3, 9),
    money: Decimal.parse('1.5'),
    ids: [1, 2],
    filter: const Filter(a: 'f'),
    deep: const Filter(a: 'd'),
    colors: [Color.red],
    raw: 'a/b',
    json: const Filter(a: 'j'),
    price: Decimal.parse('2.5'),
    maybe: Color.red,
    plain: Color.red,
    xColor: Color.green,
    xText: 't',
    xWhen: DateTime.utc(2020),
    xIds: [3, 4],
    xMaybe: 'm',
  );
  port.send({'empty': empty, 'full': sent()});
}

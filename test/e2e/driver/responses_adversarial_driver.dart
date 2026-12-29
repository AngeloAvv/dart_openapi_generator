// Driver of test/e2e/responses_adversarial_e2e_test.dart. Copied next to the
// generated code and run in its own isolate: it answers colliding names,
// awkward parameters and headers, HEAD and every shape of error body.
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'generated.dart';

class _Adapter implements HttpClientAdapter {
  int status = 200;
  String body = '';
  Map<String, List<String>> headers = {};
  late RequestOptions request;
  @override
  Future<ResponseBody> fetch(
    RequestOptions o,
    Stream<Uint8List>? s,
    Future<void>? c,
  ) async {
    request = o;
    return ResponseBody.fromString(
      body,
      status,
      headers: {
        if (body.isNotEmpty)
          Headers.contentTypeHeader: [Headers.jsonContentType],
        ...headers,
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
  final client = ApiClient(dio: dio);
  final api = client.default_;
  final out = <String, String>{};

  void answer(
    int status, [
    Object? body,
    Map<String, String> headers = const {},
  ]) {
    adapter
      ..status = status
      ..body = body == null ? '' : jsonEncode(body)
      ..headers = {
        for (final MapEntry(:key, :value) in headers.entries) key: [value],
      };
  }

  String show(Object? value) => switch (value) {
    Item() => 'Item(${value.name})',
    List() => '[${value.map(show).join(', ')}]',
    Map() =>
      '{${value.entries.map((e) => '${e.key}: ${show(e.value)}').join(', ')}}',
    DateTime() => value.toIso8601String(),
    _ => '$value',
  };

  Future<void> run(String key, Future<Object?> Function() call) async {
    try {
      out[key] = show(await call());
    } on ApiException catch (e) {
      out[key] = 'throws ${e.runtimeType}';
    } catch (e) {
      out[key] = 'throws ${e.runtimeType} $e';
    }
  }

  Future<void> fail(
    String key,
    Future<Object?> Function() call,
    String Function(ApiResponseException) read,
  ) async {
    try {
      out[key] = 'returned ${await call()}';
    } on ApiResponseException catch (e) {
      try {
        out[key] = read(e);
      } catch (error) {
        out[key] = 'threw $error';
      }
    } catch (e) {
      out[key] = 'throws ${e.runtimeType}';
    }
  }

  answer(200, {'name': 'a'});
  await run('tagged', () => client.first.readTagged());

  // Every operation reaches its own path, whatever it ends up being called.
  answer(200, {'name': 'a'});
  final calls = <Future<Object?> Function()>[
    api.getItem,
    api.getItem2,
    api.getItem22,
    api.getItemWithResponse,
    api.getItemRequest,
    api.getItemError,
  ];
  final paths = <String>[];
  for (final call in calls) {
    await call();
    paths.add(adapter.request.path);
  }
  out['clashPaths'] = paths.join(' ');

  answer(200, {'name': 'a'});
  await run('params', () async {
    await api.sendParams(
      Item(name: 'b'),
      response2: 'r',
      data2: 'd',
      e: 'e',
      source: 's',
      status: 't',
      error: 'o',
      utf8: 'u',
      int: 'i',
      typed: 'y',
    );
    return adapter.request.uri.query;
  });
  answer(404, {'name': 'n'});
  await fail(
    'params404',
    () => api.sendParams(Item(name: 'b'), e: 'e', source: 's'),
    (e) => e is SendParams404Exception ? show(e.body) : '${e.runtimeType}',
  );
  answer(500, {'name': 'n'});
  await fail(
    'paramsDefault',
    () => api.sendParams(Item(name: 'b')),
    (e) => e is SendParamsDefaultException ? show(e.body) : '${e.runtimeType}',
  );

  final names = {
    for (final (i, name)
        in [
          'X-Rate-Limit',
          'x_rate_limit',
          'headers',
          'hash-code',
          '200',
          '_headers',
          'int',
          'to-string',
          'runtime-type',
          'no-such-method',
          'value',
          'double',
          'identical',
          'String',
        ].indexed)
      name: '$i',
  };
  String read(ReadNamesResponseHeaders h) => [
    h.xRateLimit,
    h.xRateLimit2,
    h.headers,
    h.hashCode_,
    h.n200,
    h.headers2,
    h.int2,
    h.toString_,
    h.runtimeType_,
    h.noSuchMethod_,
    h.value,
    h.double2,
    h.identical2,
    h.string,
  ].join(' ');
  answer(200, null, names);
  await run(
    'headerNames',
    () async => read((await api.readNamesWithResponse()).typedHeaders),
  );

  answer(200, null, {'x-total': '3'});
  await run(
    'head',
    () async => (await api.checkHeadWithResponse()).typedHeaders.xTotal,
  );
  // HEAD declaring a body keeps the return type it had.
  await run('headPlain', api.checkHead);
  answer(404, null, {'x-why': 'gone'});
  await fail(
    'head404',
    api.checkHeadWithResponse,
    (e) =>
        e is CheckHead404Exception
            ? '${e.typedHeaders.xWhy}'
            : '${e.runtimeType}',
  );
  answer(200, null, {'x-total': '4'});
  await run(
    'headDefault',
    () async => (await api.checkDefaultWithResponse()).typedHeaders.xTotal,
  );

  answer(200, {'name': 'a'});
  await run('lower200', () async => (await api.readLowerWithResponse()).data);
  answer(201, 'red');
  await run('lower2xx', () async => (await api.readLowerWithResponse()).data);
  answer(418, {'name': 'n'});
  await fail(
    'lower4xx',
    api.readLower,
    (e) => e is ReadLower4XXException ? show(e.body) : '${e.runtimeType}',
  );
  answer(503);
  await fail('lower5xx', api.readLower, (e) => '${e.runtimeType}');

  final circle = {'kind': 'circle', 'radius': 1};
  final bodies = <int, Object?>{
    400: [
      {'a': 'x'},
    ],
    401: 7,
    402: 'red',
    403: 'y',
    404: {'name': 'n'},
    405: circle,
    406: 6,
    407: '2026-01-02T03:04:05.000Z',
    408: '6f9619ff-8b86-4011-b42d-00c04fc964ff',
    409: {
      'k': {'name': 'n'},
    },
    410: circle,
    411: ['blue'],
    412: {'any': 1},
    413: 1.5,
    414: [
      {'name': 'n'},
    ],
    415: [circle],
    416: {'a': 'x'},
    417: 2,
    418: true,
    419: {'name': 'n'},
    420: ['s'],
    421: {'name': 'n'},
  };
  for (final MapEntry(key: status, value: body) in bodies.entries) {
    for (final empty in [false, true]) {
      answer(status, empty ? null : body);
      await fail('${empty ? 'empty' : 'error'}$status', api.readErrors, (e) {
        if (e.runtimeType == ApiResponseException) return 'plain';
        final Object? decoded = (e as dynamic).body;
        return switch (decoded) {
          null => 'null',
          List(:final first) => first.runtimeType.toString(),
          Map() || DateTime() || num() || bool() => show(decoded),
          _ => decoded.runtimeType.toString(),
        };
      });
    }
  }

  port.send(out);
}

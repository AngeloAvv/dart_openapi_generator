// Driver of test/e2e/transport_e2e_test.dart. Copied next to the code generated
// from multipart_files.yaml and run in its own isolate: it exercises the
// transport layer, with and without Dio.
import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'generated.dart';

/// Answers each request with the next of [statuses], once its body is read.
class _Adapter implements HttpClientAdapter {
  final statuses = <int>[];
  final bodies = <String>[];
  Completer<void>? hanging;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bytes = BytesBuilder();
    await requestStream?.forEach(bytes.add);
    bodies.add(latin1.decode(bytes.takeBytes()));
    if (hanging case final reached?) {
      reached.complete();
      await Completer<void>().future;
    }
    return ResponseBody.fromString(
      '{"id":"1"}',
      statuses.isEmpty ? 200 : statuses.removeAt(0),
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// A transport that is no HTTP client at all.
class _Canned implements ApiTransport {
  ApiRequest? last;
  Object? error;

  @override
  Uri resolve(ApiRequest request) => Uri.parse('canned:${request.path}');

  @override
  Future<ApiRawResponse> send(ApiRequest request) async {
    if (error case final error?) throw error;
    last = request;
    return ApiRawResponse(
      request: request,
      uri: resolve(request),
      statusCode: 200,
      headers: const {},
      data: const {'id': 'canned'},
    );
  }
}

Future<String> outcome(Future<Object?> Function() run) async {
  try {
    final value = await run();
    return 'ok ${value is ApiRawResponse ? value.data : value}';
  } on ApiTransportException catch (e) {
    return '${e.kind.name} ${e.cause is DioException ? 'dio' : e.cause} ${e.method} ${e.uri}';
  } catch (e) {
    return '${e.runtimeType}';
  }
}

Future<void> main(List<String> args, SendPort port) async {
  final result = <String, Object?>{};
  final adapter = _Adapter();
  final dio = Dio(BaseOptions(baseUrl: 'https://api.test/v1'))
    ..httpClientAdapter = adapter;

  final upload = DocumentUpload(
    file: ApiMultipartFile.fromBytes([1, 2, 3], filename: 'a.bin'),
    title: 'T',
  );

  // No Dio.
  final canned = _Canned();
  final document = await ApiClient(
    transport: canned,
  ).documents.uploadDocument(upload);
  result['canned'] = '${document.id} ${canned.last!.body.runtimeType}';

  // What an interceptor of Dio sees.
  final seen = <String>[];
  final native = InterceptorsWrapper(
    onRequest: (options, handler) {
      final tags = options.queryParameters['tags'] as ListParam<Object?>;
      seen
        ..add('${tags.value} ${tags.format.name}')
        ..add('${options.queryParameters['q']}')
        ..add('${options.data is Map} ${(options.data as Map)['name']}')
        ..add('${options.extra['security']}')
        ..add('${options.uri}');
      handler.next(options);
    },
  );
  dio.interceptors.add(native);
  await DioTransport(dio).send(
    const ApiRequest(
      method: 'POST',
      path: '/things?raw=a/b',
      queryParameters: {
        'q': 'x y',
        'tags': ApiListParam(['a', 'b,c'], ApiListFormat.csv),
      },
      body: ApiJsonBody({'name': 'n'}),
      extra: {'security': <Object?>[]},
    ),
  );
  dio.interceptors.remove(native);
  result['native'] = seen;

  // A retry of a multipart request, by an interceptor of the client.
  adapter.bodies.clear();
  adapter.statuses.add(401);
  final tokens = <String>[];
  await ApiClient(
    transport: DioTransport(dio),
    interceptors: [
      ApiInterceptor.from((request, next) async {
        try {
          return await next(request);
        } on ApiResponseException catch (e) {
          if (e.statusCode != 401) rethrow;
          tokens.add('refreshed');
          return next(request);
        }
      }),
    ],
  ).documents.uploadDocument(upload);
  String parts(String body) =>
      body.replaceAll(RegExp(r'--dio-boundary-\d+'), '--');
  result['retry'] = [
    tokens.join(),
    adapter.bodies.length,
    parts(adapter.bodies.first) == parts(adapter.bodies.last),
    adapter.bodies.last.contains('\u0001\u0002\u0003'),
  ];

  // The order of the interceptors, and one that answers by itself.
  final order = <String>[];
  ApiInterceptor trace(String name) =>
      ApiInterceptor.from((request, next) async {
        order.add('>$name');
        final response = await next(request);
        order.add('<$name');
        return response;
      });
  const request = ApiRequest(method: 'GET', path: '/x');
  await ApiTransport.intercepted(canned, [
    trace('a'),
    trace('b'),
  ]).send(request);
  result['order'] = order.join(' ');
  canned.last = null;
  await ApiTransport.intercepted(canned, [
    ApiInterceptor.from(
      (request, next) async => ApiRawResponse(
        request: request,
        uri: Uri(),
        statusCode: null,
        headers: const {},
      ),
    ),
  ]).send(request);
  result['answered'] = canned.last == null;

  // Errors of an interceptor.
  Future<String> failing(Object error) => outcome(
    () => ApiTransport.intercepted(canned, [
      ApiInterceptor.from((request, next) => throw error),
    ]).send(request),
  );
  result['thrown'] = await failing('boom');
  // Those of the transport are left as they are.
  canned.error = ArgumentError('misuse');
  result['inner'] = await outcome(
    () => ApiTransport.intercepted(canned, [trace('a')]).send(request),
  );
  canned.error = null;

  // A cancellation while an interceptor waits, before and during a request.
  final waiting = ApiCancelToken();
  final entered = Completer<void>();
  final pending = outcome(
    () => ApiTransport.intercepted(canned, [
      ApiInterceptor.from((request, next) {
        entered.complete();
        return Completer<ApiRawResponse>().future;
      }),
    ]).send(ApiRequest(method: 'GET', path: '/x', cancelToken: waiting)),
  );
  await entered.future;
  waiting
    ..cancel('enough')
    ..cancel('ignored');
  result['cancelledWaiting'] = await pending;
  result['cancelledBefore'] = await outcome(
    () => DioTransport(
      dio,
    ).send(ApiRequest(method: 'GET', path: '/x', cancelToken: waiting)),
  );
  final reached = adapter.hanging = Completer<void>();
  final flying = ApiCancelToken();
  final sent = outcome(
    () => ApiTransport.intercepted(DioTransport(dio), [
      trace('a'),
    ]).send(ApiRequest(method: 'GET', path: '/x', cancelToken: flying)),
  );
  await reached.future;
  flying.cancel();
  result['cancelledFlying'] = await sent;

  // The helpers of a request.
  final changed = const ApiRequest(
    method: 'GET',
    path: '/x?a=1&key=old#f',
    headers: {'authorization': 'old', 'b': 'c'},
  ).withHeader('Authorization', 'new').withQueryParameter('key', 'k');
  result['changed'] =
      '${changed.headers} ${changed.path} ${changed.queryParameters}';

  // A form made from a map has the parts Dio gives it.
  final map = <String, dynamic>{
    'a': 1,
    'none': null,
    'list': ['x', null, 'y'],
    'map': {
      'k': true,
      'deep': {'z': 1.5},
    },
    'maps': [
      {'n': 1},
      ['p', 'q'],
    ],
  };
  final ours = ApiMultipartBody.fromMap({
    ...map,
    'file': ApiMultipartFile.fromString('f'),
  });
  result['fields'] = [for (final e in ours.fields) '${e.key}=${e.value}'];
  result['dioFields'] = [
    for (final e in FormData.fromMap(map).fields) '${e.key}=${e.value}',
  ];
  result['files'] = [for (final e in ours.files) e.key];

  // The text of a part, in its charset.
  Future<String> text(String type) async {
    final file = ApiMultipartFile.fromString('é', contentType: type);
    return '${file.contentType} ${await file.open().first} ${file.length}';
  }

  result['text'] = [
    await text('text/csv'),
    await text('text/csv; charset="ISO-8859-1"; header=present'),
    await text('text/csv; charset=unknown'),
  ];

  port.send(result);
}

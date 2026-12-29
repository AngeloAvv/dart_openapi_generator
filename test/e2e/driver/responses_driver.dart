// Driver of test/e2e/responses_e2e_test.dart. Copied next to the generated
// code and run in its own isolate: it answers each request with a canned
// status, body and headers, and sends back what the generated client returned
// or threw.
import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'generated.dart';

class _CannedAdapter implements HttpClientAdapter {
  int status = 200;
  String body = '';
  String? contentType = Headers.jsonContentType;
  Map<String, List<String>> headers = const {};
  DioExceptionType? failure;
  RequestOptions? last;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    last = options;
    if (failure case final type?) {
      throw DioException(
        requestOptions: options,
        type: type,
        error: 'broken pipe, uri = ${options.uri}',
      );
    }
    return ResponseBody.fromString(
      body,
      status,
      headers: {
        if (contentType case final type?) Headers.contentTypeHeader: [type],
        ...headers,
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final adapter = _CannedAdapter();
  final dio = Dio(BaseOptions(baseUrl: 'https://user:secret@api.test'))
    ..httpClientAdapter = adapter;
  final client = ApiClient(dio: dio);
  final items = client.items;
  final api = client.default_;
  final result = <String, String>{};

  String show(Object? value) => switch (value) {
    final Item v => 'Item(${v.name})',
    final Problem v => 'Problem(${v.code})',
    final ApiResponse2 v => 'ApiResponse2(${v.message})',
    final GetShapeResponse v => 'Square(${v.side})',
    final GetShapeStatus201response v => 'Circle(${v.radius})',
    final CreateItemStatus400response v => 'Invalid(${v.field})',
    final Uint8List v => 'bytes(${String.fromCharCodes(v)})',
    final List<Object?> v => '[${v.map(show).join(', ')}]',
    _ => '$value',
  };

  String describe(Object error) => switch (error) {
    final GetItem404Exception2 e =>
      '404 ${show(e.body)} retry=${e.typedHeaders.retryAfter}',
    final GetItem4XXException e => '4XX ${e.statusCode} ${e.body}',
    final GetItemDefaultException e =>
      'default ${e.statusCode} ${show(e.body)}',
    final DeleteItem404Exception e => 'delete404 ${e.rawBody}',
    final CreateItem400Exception e =>
      'create400 ${show(e.body)} ${e.typedHeaders.xField}',
    final GetFile404Exception e => 'file404 ${show(e.body)}',
    final GetFile410Exception e => 'file410 ${show(e.body)}',
    final GetTextMix404Exception e => 'text404 ${show(e.body)}',
    final GetTextMixDefaultException e => 'textDefault ${e.body}',
    final GetRanged5XXException e => 'ranged5XX ${e.statusCode}',
    final ApiResponseException e => 'plain ${e.statusCode} ${e.rawBody}',
    final ApiTransportException e => 'transport ${e.kind.name}',
    _ => '${error.runtimeType}',
  };

  Future<void> run(
    String name,
    Future<Object?> Function() request, {
    int status = 200,
    String body = '',
    String? contentType = Headers.jsonContentType,
    Map<String, List<String>> headers = const {},
    DioExceptionType? failure,
  }) async {
    adapter
      ..status = status
      ..body = body
      ..contentType = contentType
      ..headers = headers
      ..failure = failure;
    try {
      result[name] = show(await request());
    } catch (error) {
      result[name] = describe(error);
    }
  }

  Future<Object?> twin(Future<ApiResponse<Object?>> call) async {
    final response = await call;
    return '${response.statusCode} ${show(response.data)}';
  }

  const item = '{"name":"a"}';
  const problem = '{"code":"x"}';
  await run('plain', () => items.getItem('1'), body: item);
  await run('twin', () => twin(items.getItemWithResponse2('1')), body: item);
  await run(
    'twin204',
    () => twin(items.getItemWithResponse2('1')),
    status: 204,
    contentType: null,
  );
  await run(
    'headers',
    () async {
      final response = await items.getItemWithResponse2('1');
      final typed = response.typedHeaders;
      Object? mutation;
      try {
        response.headers['link']!.add('x');
      } on UnsupportedError {
        mutation = 'unmodifiable';
      }
      return [
        typed.xRateLimit,
        typed.link,
        typed.xTags,
        typed.xCounts,
        typed.etag,
        typed.xExpires?.toIso8601String(),
        typed.xState,
        typed.xRequestId?.uuid,
        typed.xRatio,
        typed.xCached,
        typed.xMeta,
        response.headers['x-rate-limit'],
        mutation,
      ].join(' | ');
    },
    body: item,
    headers: {
      'X-Rate-Limit': ['7'],
      'link': ['<a>', '<b>'],
      'x-tags': ['a, b', 'c'],
      'x-counts': ['1,2'],
      'etag': ['v1'],
      'x-expires': ['2026-01-02T03:04:05Z'],
      'x-state': ['closed'],
      'x-request-id': ['6f9619ff-8b86-4011-b42d-00c04fc964ff'],
      'x-ratio': ['1.5'],
      'x-cached': ['true'],
      'x-meta': ['a,1'],
    },
  );
  await run('missingHeaders', () async {
    final typed = (await items.getItemWithResponse2('1')).typedHeaders;
    return '${typed.xRateLimit} ${typed.xTags} ${typed.etag}';
  }, body: item);
  await run(
    'missingRequired',
    () async {
      try {
        await items.getItem('1');
      } on GetItem404Exception2 catch (e) {
        try {
          return e.typedHeaders.retryAfter;
        } on StateError catch (error) {
          return error.message;
        }
      }
      return null;
    },
    status: 404,
    body: problem,
  );

  await run(
    'error404',
    () => items.getItem('1'),
    status: 404,
    body: problem,
    headers: {
      'retry-after': ['3'],
    },
  );
  await run(
    'error4XX',
    () => items.getItem('1'),
    status: 418,
    body: 'teapot',
    contentType: 'text/plain',
  );
  await run(
    'errorDefault',
    () => items.getItem('1'),
    status: 500,
    body: problem,
  );
  await run(
    'errorHtml',
    () => items.getItem('1'),
    status: 404,
    body: '<html>',
    contentType: 'text/html',
  );
  await run(
    'errorMissingField',
    () => items.getItem('1'),
    status: 500,
    body: '{}',
  );
  await run('errorEmpty', () => items.getItem('1'), status: 500);
  await run(
    'undeclared',
    () => items.deleteItem('1'),
    status: 409,
    body: '"no"',
  );
  await run('noBody', () => items.deleteItem('1'), status: 404, body: '"gone"');
  await run('deleted', () async {
    final response = await items.deleteItemWithResponse('1');
    return response.statusCode;
  }, status: 204);
  await run(
    'componentResponse',
    () => items.createItem(const Item(name: 'a')),
    status: 400,
    body: '{"field":"name"}',
    headers: {
      'x-field': ['name'],
    },
  );
  await run(
    'variant',
    () => items.createItemForm(const Item(name: 'a')),
    status: 400,
    body: '{"field":"form"}',
  );
  await run(
    'created',
    () => twin(items.createItemFormWithResponse(const Item(name: 'a'))),
    status: 201,
    body: item,
  );
  await run(
    'existingName',
    () => twin(items.getItemWithResponseWithResponse()),
    body: '{"message":"m"}',
  );
  await run('list', () => twin(items.listItemsWithResponse()), body: '[$item]');
  await run(
    'list204',
    () => twin(items.listItemsWithResponse()),
    status: 204,
    contentType: null,
  );
  await run('plainList', items.listItems, body: '[$item]');

  await run(
    'square',
    () => twin(api.getShapeWithResponse()),
    body: '{"side":1}',
  );
  await run(
    'circle',
    () => twin(api.getShapeWithResponse()),
    status: 201,
    body: '{"radius":2}',
  );
  await run('ranged200', () => twin(api.getRangedWithResponse()), body: item);
  await run(
    'ranged2XX',
    () => twin(api.getRangedWithResponse()),
    status: 202,
    body: problem,
  );
  await run('ranged5XX', api.getRanged, status: 503);
  await run(
    'accepted404',
    () async {
      final response = await api.getRangedWithResponse(
        validateStatus: (status) => true,
      );
      return '${response.statusCode} ${show(response.data)}';
    },
    status: 404,
    body: item,
  );

  await run('mixedJson', api.getMixed, body: item);
  await run(
    'mixedJsonTwin',
    () => twin(api.getMixedWithResponse()),
    body: item,
  );
  await run(
    'mixedBytes',
    () => twin(api.getMixedWithResponse()),
    status: 201,
    body: 'raw',
    contentType: 'application/octet-stream',
  );
  await run(
    'mixedText',
    () => twin(api.getMixedWithResponse()),
    status: 202,
    body: 'hello',
    contentType: 'text/plain',
  );
  await run(
    'textMixText',
    api.getTextMix,
    body: 'hi',
    contentType: 'text/plain',
  );
  await run(
    'textMixJson',
    () => twin(api.getTextMixWithResponse()),
    status: 201,
    body: item,
  );
  await run('textError404', api.getTextMix, status: 404, body: problem);
  await run(
    'textErrorDefault',
    api.getTextMix,
    status: 500,
    body: 'down',
    contentType: 'text/plain',
  );
  await run(
    'file',
    api.getFile,
    body: 'data',
    contentType: 'application/octet-stream',
  );
  await run('bytesError', api.getFile, status: 404, body: problem);
  await run('bytesErrorList', api.getFile, status: 410, body: '["a"]');
  await run(
    'bytesErrorHtml',
    () async {
      try {
        await api.getFile();
      } on ApiResponseException catch (e) {
        return '${e.runtimeType} ${String.fromCharCodes(e.rawBody as List<int>)}';
      }
      return null;
    },
    status: 404,
    body: '<html>',
    contentType: 'text/html',
  );
  await run(
    'defaultIsSuccess',
    () async {
      final response = await api.getDefaultWithResponse();
      return '${show(response.data)} ${response.typedHeaders.xTotal}';
    },
    body: item,
    headers: {
      'x-total': ['9'],
    },
  );
  await run('defaultRejected', api.getDefault, status: 500, body: item);

  for (final type in [
    DioExceptionType.connectionTimeout,
    DioExceptionType.sendTimeout,
    DioExceptionType.receiveTimeout,
    DioExceptionType.cancel,
    DioExceptionType.connectionError,
    DioExceptionType.badCertificate,
    DioExceptionType.unknown,
  ]) {
    await run(type.name, () => items.getItem('1'), failure: type);
  }

  adapter.failure = DioExceptionType.connectionError;
  try {
    await items.getItem('1', headers: {'a': 'b'});
  } on ApiException catch (e) {
    final cause = e.cause as DioException;
    result['details'] = [
      cause.type.name,
      identical(e.stackTrace, cause.stackTrace),
      e.method,
      e.uri.path,
    ].join(' ');
    result['transportText'] = '$e';
  }
  adapter
    ..failure = null
    ..status = 418
    ..body = 'no'
    ..contentType = 'text/plain';
  try {
    await client.items.getItem('a?token=hidden');
  } on ApiException catch (e, stackTrace) {
    result['responseText'] = '$e';
    result['rethrown'] = '${'$stackTrace' == '${e.stackTrace}'}';
  }
  dio.options.queryParameters = {'api_key': 'hidden'};
  try {
    await items.getItem('1');
  } on ApiException catch (e) {
    result['redacted'] = '$e';
    result['query'] = e.uri.query;
  }

  port.send(result);
}

// Driver of test/e2e/exceptions_e2e_test.dart. Copied next to the generated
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
  final client = ApiClient(transport: DioTransport(dio));
  final items = client.items;
  final api = client.default_;
  final result = <String, String>{};

  String show(Object? value) => switch (value) {
    final Item v => 'Item(${v.name})',
    final Problem v => 'Problem(${v.code})',
    final CreateItemStatus400response v => 'Invalid(${v.field})',
    final Uint8List v => 'bytes(${String.fromCharCodes(v)})',
    final List<Object?> v => '[${v.map(show).join(', ')}]',
    _ => '$value',
  };

  String describe(Object error) => switch (error) {
    final GetItem404Exception2 e =>
      '404 ${show(e.body)} retry=${e.headers['retry-after']?.join()}',
    final GetItem4XXException e => '4XX ${e.statusCode} ${e.body}',
    final GetItemDefaultException e =>
      'default ${e.statusCode} ${show(e.body)}',
    final DeleteItem404Exception e => 'delete404 ${e.rawBody}',
    final CreateItem400Exception e => 'create400 ${show(e.body)}',
    final GetFile404Exception e => 'file404 ${show(e.body)}',
    final GetFile410Exception e => 'file410 ${show(e.body)}',
    final GetTextMix404Exception e => 'text404 ${show(e.body)}',
    final GetTextMixDefaultException e => 'textDefault ${e.body}',
    final GetPlainError500Exception e => 'plain500 ${e.body}',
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

  const item = '{"name":"a"}';
  const problem = '{"code":"x"}';
  await run('plain', () => items.getItem('1'), body: item);
  await run(
    'error404',
    () => items.getItem('1'),
    status: 404,
    body: problem,
    headers: {
      'Retry-After': ['3'],
    },
  );
  await run(
    'unmodifiable',
    () async {
      try {
        await items.getItem('1');
      } on ApiResponseException catch (e) {
        try {
          e.headers['retry-after']!.add('x');
        } on UnsupportedError {
          return 'unmodifiable';
        }
      }
      return null;
    },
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
  // Dio fails to read this one, so no response reaches the generated code.
  await run('errorMalformed', () => items.getItem('1'), status: 404, body: '{');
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
  await run(
    'componentResponse',
    () => items.createItem(const Item(name: 'a')),
    status: 400,
    body: '{"field":"name"}',
  );
  await run(
    'variant',
    () => items.createItemForm(const Item(name: 'a')),
    status: 400,
    body: '{"field":"form"}',
  );
  await run('ranged5XX', api.getRanged, status: 503);
  await run(
    'textMixText',
    api.getTextMix,
    body: 'hi',
    contentType: 'text/plain',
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
    'textErrorEmpty',
    api.getTextMix,
    status: 500,
    body: '',
    contentType: 'text/plain',
  );
  await run(
    'plainErrorEmpty',
    api.getPlainError,
    status: 500,
    body: '',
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
  await run('defaultIsSuccess', api.getDefault, body: item);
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
  // The message of the cause quotes a URL, with a comma before the key.
  final leaking = ApiTransportException(
    cause: StateError('GET https://api.test/a,b?api_key=hidden failed'),
    stackTrace: StackTrace.empty,
    method: 'GET',
    uri: Uri.parse('https://api.test/a,b?api_key=hidden'),
    kind: ApiTransportErrorKind.unknown,
  );
  result['causeText'] = '$leaking';
  dio.options.queryParameters = {'api_key': 'hidden'};
  try {
    await items.getItem('1');
  } on ApiException catch (e) {
    result['redacted'] = '$e';
    result['query'] = e.uri.query;
  }

  port.send(result);
}

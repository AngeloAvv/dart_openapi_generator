// Driver of test/e2e/mixed_bodies_e2e_test.dart. Copied next to the generated
// code and run in its own isolate: it answers operations whose 2xx responses
// have different shapes with empty and unexpected bodies.
import 'dart:isolate';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'generated.dart';

class _Adapter implements HttpClientAdapter {
  int status = 200;
  String body = '';
  String? contentType;
  @override
  Future<ResponseBody> fetch(
    RequestOptions o,
    Stream<Uint8List>? s,
    Future<void>? c,
  ) async => ResponseBody.fromString(
    body,
    status,
    headers: {
      if (contentType case final t?) Headers.contentTypeHeader: [t],
    },
  );
  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final adapter = _Adapter();
  final out = <String, String>{};
  for (final base in <ResponseType>[ResponseType.json, ResponseType.plain]) {
    final dio = Dio(
      BaseOptions(baseUrl: 'https://api.test', responseType: base),
    )..httpClientAdapter = adapter;
    final api = ApiClient(transport: DioTransport(dio)).default_;
    final ops = <String, Future<Object?> Function()>{
      'modelOp': api.modelOp,
      'nullableOp': api.nullableOp,
      'listOp': api.listOp,
      'nlistOp': api.nlistOp,
      'scalarOp': api.scalarOp,
      'nscalarOp': api.nscalarOp,
      'mapOp': api.mapOp,
      'anyOp': api.anyOp,
      'textOp': api.textOp,
      'twoOp': api.twoOp,
      'textJsonOp': api.textJsonOp,
      'bytesJsonOp': api.bytesJsonOp,
    };
    for (final MapEntry(:key, :value) in ops.entries) {
      for (final (label, status, body, type)
          in <(String, int, String, String?)>[
            ('204', 204, '', null),
            ('204json', 204, '', 'application/json'),
            ('204text', 204, '', 'text/plain'),
            ('200empty', 200, '', null),
            ('200item', 200, '{"name":"a"}', 'application/json'),
            ('200list', 200, '[1]', 'application/json'),
          ]) {
        adapter
          ..status = status
          ..body = body
          ..contentType = type;
        String r;
        try {
          final v = await value();
          r =
              'ok ' +
              (v is Item
                  ? 'Item'
                  : v is Uint8List
                  ? 'bytes(' + v.length.toString() + ')'
                  : v.toString());
        } on DioException catch (e) {
          r = 'throws DioException ' + e.error.runtimeType.toString();
        } catch (e) {
          var t = e.runtimeType.toString();
          try {
            t += ' ' + (e as ApiException).cause.runtimeType.toString();
          } catch (_) {}
          r = 'throws ' + t;
        }
        out[base.name + ' ' + key + ' ' + label] = r;
      }
    }
  }
  final dio = Dio(BaseOptions(baseUrl: 'https://api.test'))
    ..httpClientAdapter = adapter;
  final api = ApiClient(transport: DioTransport(dio)).default_;
  final twins = <String, Future<ApiResponse<Object?>> Function()>{
    'model': api.modelOpWithResponse,
    'nullable': api.nullableOpWithResponse,
    'scalar': api.scalarOpWithResponse,
    'any': api.anyOpWithResponse,
  };
  for (final MapEntry(:key, :value) in twins.entries) {
    for (final status in [200, 204]) {
      adapter
        ..status = status
        ..body = ''
        ..contentType = null;
      try {
        out['twin $key $status'] = 'ok ${(await value()).data}';
      } catch (e) {
        out['twin $key $status'] = 'throws ${e.runtimeType}';
      }
    }
  }
  adapter.status = 404;
  try {
    await api.modelOp();
  } on ApiResponseException catch (e) {
    out['error model'] = '${e.runtimeType} [${e.rawBody}]';
  }
  try {
    await api.nullableOp();
  } on NullableOp404Exception catch (e) {
    out['error nullable'] = '${e.body}';
  } on ApiResponseException catch (e) {
    out['error nullable'] = '${e.runtimeType}';
  }

  // What a rejected status carries, and how a body that is no JSON fails, do
  // not depend on the media types of the other 2xx responses.
  for (final (key, op, twinOp)
      in <(String, Future<Object?> Function(), Future<Object?> Function())>[
        ('textJson', api.textJsonOp, api.textJsonOpWithResponse),
        ('bytesJson', api.bytesJsonOp, api.bytesJsonOpWithResponse),
        ('textBytes', api.textBytesOp, api.textBytesOpWithResponse),
      ]) {
    for (final (label, call, status, body, type) in [
      ('404', op, 404, '{"name":"a"}', 'application/json'),
      ('twin 404', twinOp, 404, '{"name":"a"}', 'application/json'),
      ('200', op, 200, 'hello', 'text/plain'),
    ]) {
      adapter
        ..status = status
        ..body = body
        ..contentType = type;
      try {
        out['$key $label'] = 'ok ${await call()}';
      } on ApiException catch (e) {
        final data = e is ApiResponseException ? e.rawBody : null;
        final typed = switch (e) {
          TextJsonOp404Exception(:final body) => ' ${body.name}',
          BytesJsonOp404Exception(:final body) => ' ${body.name}',
          _ => '',
        };
        out['$key $label'] =
            (data is Map
                ? 'Map'
                : data is String
                ? 'String'
                : data is Uint8List
                ? 'Uint8List'
                : '${e.cause.runtimeType}') +
            typed;
      }
    }
  }

  // A string error body: Dio may deliver a JSON `""` and an absent one alike.
  for (final (key, call) in <(String, Future<Object?> Function())>[
    ('string', api.stringErrorOp),
    ('string twin', api.stringErrorOpWithResponse),
    ('bytes', api.bytesStringErrorOp),
    ('bytes twin', api.bytesStringErrorOpWithResponse),
    ('split', api.splitStringErrorOp),
    ('split twin', api.splitStringErrorOpWithResponse),
  ]) {
    for (final status in [404, 410]) {
      for (final (label, body, type) in <(String, String, String?)>[
        ('quotes', '""', 'application/json'),
        ('empty', '', null),
        ('emptyJson', '', 'application/json'),
        ('word', '"no"', 'application/json'),
        ('null', 'null', 'application/json'),
      ]) {
        adapter
          ..status = status
          ..body = body
          ..contentType = type;
        try {
          out['$key $status $label'] = 'ok ${await call()}';
        } on ApiResponseException catch (e) {
          final Object? read = switch (e) {
            StringErrorOp404Exception(:final body) => body,
            StringErrorOp410Exception(:final body) => body,
            BytesStringErrorOp404Exception(:final body) => body,
            BytesStringErrorOp410Exception(:final body) => body,
            SplitStringErrorOp404Exception(:final body) => body,
            SplitStringErrorOp410Exception(:final body) => body,
            _ => 'untyped',
          };
          out['$key $status $label'] = '[$read]';
        }
      }
    }
  }

  port.send(out);
}

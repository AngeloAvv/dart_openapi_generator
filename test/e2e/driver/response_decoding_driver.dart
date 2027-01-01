// Driver of test/e2e/response_decoding_e2e_test.dart. Copied next to the
// generated code and run in its own isolate: empty and malformed success
// bodies, and headers whose types only look alike.
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'generated.dart';

class _Adapter implements HttpClientAdapter {
  int status = 200;
  List<int> body = const [];
  String? contentType;
  Map<String, List<String>> headers = const {};

  @override
  Future<ResponseBody> fetch(
    RequestOptions o,
    Stream<Uint8List>? s,
    Future<void>? c,
  ) async => ResponseBody.fromBytes(
    body,
    status,
    headers: {
      if (contentType case final type?) Headers.contentTypeHeader: [type],
      ...headers,
    },
  );

  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final adapter = _Adapter();
  final dio = Dio(BaseOptions(baseUrl: 'https://api.test'))
    ..httpClientAdapter = adapter;
  final api = ApiClient(transport: DioTransport(dio)).default_;
  final out = <String, String>{};

  String show(Object? value) => switch (value) {
    final Uint8List v => 'bytes ${v.length}',
    final Item v => 'Item(${v.name})',
    _ => '[$value]',
  };

  Future<void> run(
    String key,
    Future<Object?> Function() call, {
    int status = 200,
    String body = '',
    List<int>? bytes,
    String? contentType,
  }) async {
    adapter
      ..status = status
      ..body = bytes ?? body.codeUnits
      ..contentType = contentType;
    try {
      final value = await call();
      out[key] = show(value is ApiResponse ? value.data : value);
    } on ApiTransportException catch (e) {
      out[key] = 'transport ${e.kind.name}';
    } on ApiDecodingException catch (e) {
      out[key] =
          'decoding ${e.cause is StateError ? 'StateError' : e.cause.runtimeType}';
    } catch (e) {
      out[key] = e is StateError ? 'StateError' : '${e.runtimeType}';
    }
  }

  const json = 'application/json';
  for (final (name, plain, twin)
      in <(String, Future<Object?> Function(), Future<Object?> Function())>[
        ('int', api.intOp, api.intOpWithResponse),
        ('nint', api.nintOp, api.nintOpWithResponse),
        ('num', api.numOp, api.numOpWithResponse),
        ('bool', api.boolOp, api.boolOpWithResponse),
        ('enum', api.enumOp, api.enumOpWithResponse),
        ('nenum', api.nenumOp, api.nenumOpWithResponse),
        ('intEnum', api.intEnumOp, api.intEnumOpWithResponse),
        ('blankEnum', api.blankEnumOp, api.blankEnumOpWithResponse),
        ('date', api.dateOp, api.dateOpWithResponse),
        ('dateTime', api.dateTimeOp, api.dateTimeOpWithResponse),
        ('uuid', api.uuidOp, api.uuidOpWithResponse),
        ('nuuid', api.nuuidOp, api.nuuidOpWithResponse),
        ('decimal', api.decimalOp, api.decimalOpWithResponse),
        ('uri', api.uriOp, api.uriOpWithResponse),
        ('string', api.stringOp, api.stringOpWithResponse),
      ]) {
    for (final (label, call) in [('plain', plain), ('twin', twin)]) {
      await run('$name $label empty', call);
      await run('$name $label emptyJson', call, contentType: json);
    }
  }

  for (final status in [201, 202, 203]) {
    for (final (label, body, type) in [
      ('quotes', '""', json),
      ('empty', '', null),
      ('emptyJson', '', json),
    ]) {
      await run(
        'second $status $label',
        api.secondStringOpWithResponse,
        status: status,
        body: body,
        contentType: type,
      );
    }
  }
  for (final (label, body, type) in [
    ('quotes', '""', json),
    ('empty', '', null),
  ]) {
    await run(
      'bytesSecond $label',
      api.bytesSecondStringOpWithResponse,
      status: 201,
      body: body,
      contentType: type,
    );
  }

  for (final (name, plain, twin)
      in <(String, Future<Object?> Function(), Future<Object?> Function())>[
        ('int', api.intBytesOp, api.intBytesOpWithResponse),
        ('any', api.anyBytesOp, api.anyBytesOpWithResponse),
      ]) {
    await run('$name malformed plain', plain, body: '{', contentType: json);
    await run('$name malformed twin', twin, body: '{', contentType: json);
    final latin = [0x22, 0xff, 0x22];
    await run('$name latin plain', plain, bytes: latin, contentType: json);
    await run('$name latin twin', twin, bytes: latin, contentType: json);
  }
  await run('int quotes plain', api.intBytesOp, body: '""', contentType: json);
  await run(
    'int quotes twin',
    api.intBytesOpWithResponse,
    body: '""',
    contentType: json,
  );
  // A body of the wrong type is the decoder's failure in both.
  await run('wrong plain', api.intBytesOp, body: '"x"', contentType: json);
  await run(
    'wrong twin',
    api.intBytesOpWithResponse,
    body: '"x"',
    contentType: json,
  );
  await run('text latin plain', api.textBytesOp, bytes: [0xff]);
  await run('text latin twin', api.textBytesOpWithResponse, bytes: [0xff]);

  Future<Object?> data(Future<ApiResponse<Object?>> call) async =>
      (await call).data;
  for (final (label, body, type) in [
    ('quotes', '""', json),
    ('emptyJson', '', json),
  ]) {
    for (final (name, call) in <(String, Future<Object?> Function())>[
      ('uriReference plain', api.uriReferenceBytesOp),
      ('uriReference twin', () => data(api.uriReferenceBytesOpWithResponse())),
      (
        'union plain',
        () async => (await api.unionBytesOp() as dynamic).toJson(),
      ),
      (
        'union twin',
        () async =>
            (await data(api.unionBytesOpWithResponse()) as dynamic).toJson(),
      ),
      ('any plain', api.anyBytesOp),
      ('any twin', api.anyBytesOpWithResponse),
    ]) {
      await run('$name $label', call, body: body, contentType: type);
    }
    for (final status in [201, 202]) {
      await run(
        'bytesSecondAny $status $label',
        api.bytesSecondAnyOpWithResponse,
        status: status,
        body: body,
        contentType: type,
      );
    }
    for (final (name, call) in <(String, Future<Object?> Function())>[
      ('plain', api.bytesSecondAnyOp),
      ('twin', api.bytesSecondAnyOpWithResponse),
    ]) {
      await run(
        'anyError $name $label',
        () async {
          try {
            return await call();
          } on BytesSecondAnyOp404Exception catch (e) {
            return e.body;
          }
        },
        status: 404,
        body: body,
        contentType: type,
      );
    }
    for (final (name, call) in <(String, Future<Object?> Function())>[
      ('plain', api.textBytesErrorOp),
      ('twin', api.textBytesErrorOpWithResponse),
    ]) {
      await run(
        'splitError $name $label',
        () async {
          try {
            return await call();
          } on TextBytesErrorOp404Exception catch (e) {
            return e.body;
          }
        },
        status: 404,
        body: body,
        contentType: type,
      );
    }
  }

  adapter.headers = {
    'x-when': ['2026-01-02T03:04:05Z'],
    'x-days': ['2026-01-02T03:04:05Z'],
  };
  await run('headers', () async {
    final typed = (await api.datesOpWithResponse()).typedHeaders;
    final Object? when = typed.xWhen;
    final Object? days = typed.xDays;
    return '${when.runtimeType} $when ${days.runtimeType}';
  }, status: 201);

  port.send(out);
}

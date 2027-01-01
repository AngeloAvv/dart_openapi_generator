// Driver of test/e2e/success_bodies_e2e_test.dart. Copied next to the code
// generated from success_bodies.yaml, with each HTTP client in turn, and run in
// its own isolate against a local server.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'generated/generated.dart';

int status = 200;
String body = '';
String? contentType = 'application/json';

/// What the last request sent: its `Content-Type` and its body.
String sent = '';

Future<void> main(List<String> args, SendPort port) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final received = await utf8.decodeStream(request);
    sent = '${request.headers.value('content-type')} $received';
    final response = request.response..statusCode = status;
    response.headers.removeAll('content-type');
    if (contentType case final type?) {
      response.headers.set('content-type', type);
    }
    response.headers.set('x-trace', 'abc');
    response.add(utf8.encode(body));
    await response.close();
  });
  final api = ApiClient(baseUrl: 'http://127.0.0.1:${server.port}').default_;
  final out = <String, String>{};

  String show(Object? value) => switch (value) {
    final Cat v => 'Cat ${v.kind}',
    final Dog v => 'Dog ${v.bark}',
    final Uint8List v => 'bytes ${utf8.decode(v)}',
    final Color v => 'Color ${v.name}',
    _ => '$value',
  };

  void answer(int code, String text, [String? type = 'application/json']) {
    status = code;
    body = text;
    contentType = type;
  }

  String failure(Object error) => switch (error) {
    ApiDecodingException(:final statusCode, :final cause, :final rawBody) =>
      'decoding $statusCode ${cause is ArgumentError
          ? 'ArgumentError'
          : cause is TypeError
          ? 'TypeError'
          : cause is StateError
          ? 'StateError'
          : cause is FormatException
          ? 'FormatException'
          : cause.runtimeType} ${jsonEncode(rawBody)}',
    ApiResponseException(:final statusCode, :final rawBody) =>
      '${error.runtimeType} $statusCode ${jsonEncode(rawBody)}',
    _ => 'unexpected ${error.runtimeType}',
  };

  Future<void> run(String key, Future<Object?> Function() call) async {
    try {
      final value = await call();
      out[key] = show(value is ApiResponse ? value.data : value);
    } catch (error) {
      out[key] = failure(error);
    }
  }

  /// Both methods of an operation, answered alike.
  Future<void> both(
    String key,
    Future<Object?> Function() plain,
    Future<Object?> Function() twin,
  ) async {
    await run(key, plain);
    await run('$key twin', twin);
  }

  const cat = '{"kind":"tabby"}';
  const dog = '{"bark":"woof"}';

  // Several successful responses.
  answer(200, cat);
  await both('maybe 200', api.getMaybe, api.getMaybeWithResponse);
  answer(204, '', null);
  await both('maybe 204', api.getMaybe, api.getMaybeWithResponse);
  answer(200, cat);
  await both('created 200', api.getCreated, api.getCreatedWithResponse);
  answer(201, dog);
  await both('created 201', api.getCreated, api.getCreatedWithResponse);
  answer(201, cat);
  await both('same 201', api.getSame, api.getSameWithResponse);
  answer(202, '', null);
  await both(
    'rangeEmpty 202',
    api.getRangeEmpty,
    api.getRangeEmptyWithResponse,
  );
  answer(200, cat);
  await both(
    'rangeEmpty 200',
    api.getRangeEmpty,
    api.getRangeEmptyWithResponse,
  );
  answer(206, dog);
  await both(
    'rangeOther 206',
    api.getRangeOther,
    api.getRangeOtherWithResponse,
  );
  answer(200, cat);
  await both(
    'rangeOther 200',
    api.getRangeOther,
    api.getRangeOtherWithResponse,
  );
  answer(201, cat);
  await both(
    'defaultOnly 201',
    api.getDefaultOnly,
    api.getDefaultOnlyWithResponse,
  );
  answer(200, cat);
  await run('defaultError 200', api.getDefaultError);
  answer(500, dog);
  await run('defaultError 500', api.getDefaultError);

  // Bodies that do not fit.
  for (final (key, text, plain, twin) in <
    (String, String, Future<Object?> Function(), Future<Object?> Function())
  >[
    ('missing', '{"x":1}', api.getCat, api.getCatWithResponse),
    ('wrongType', '{"kind":5}', api.getCat, api.getCatWithResponse),
    ('notAnObject', '[1]', api.getCat, api.getCatWithResponse),
    ('noBody', '', api.getCat, api.getCatWithResponse),
    ('union', '{"x":1}', api.getPet, api.getPetWithResponse),
    ('enum', '"green"', api.getColor, api.getColorWithResponse),
    ('list', '[{"x":1}]', api.getCats, api.getCatsWithResponse),
    ('map', '{"a":{"kind":5}}', api.getCatMap, api.getCatMapWithResponse),
    ('enumList', '["green"]', api.getColors, api.getColorsWithResponse),
    ('stringList', '{"tags":[1]}', api.getTags, api.getTagsWithResponse),
    ('date', '"never"', api.getDate, api.getDateWithResponse),
  ]) {
    answer(200, text);
    await both(key, plain, twin);
  }

  answer(200, '{"x":1}');
  try {
    await api.getCat();
  } on ApiException catch (e) {
    if (e is ApiDecodingException) {
      out['details'] = [
        e.statusCode,
        e.headers['x-trace'],
        e.method,
        e.uri.path,
        e.rawBody,
        e.stackTrace.toString().contains('Cat'),
        e.toString().replaceAll(RegExp(r':\d+/'), '/'),
      ].join(' | ');
    }
  }

  answer(400, '{"x":1}');
  try {
    await api.getCat();
  } on ApiResponseException catch (e) {
    out['badError'] = [
      e.runtimeType,
      e.statusCode,
      e.headers['x-trace'],
      jsonEncode(e.rawBody),
    ].join(' | ');
  }

  // Streams.
  answer(200, '$cat\n{"x":1}\n', 'application/jsonl');
  final lines = <String>[];
  try {
    await for (final item in api.getLines()) {
      lines.add(show(item));
    }
  } catch (error) {
    lines.add(failure(error));
  }
  out['lines'] = lines.join(', ');

  answer(200, '{"kind":\n', 'application/jsonl');
  await run('cutLine', () => api.getLines().toList());

  answer(200, 'data: {"x":1}\n\ndata: {\n\n', 'text/event-stream');
  final events = await api.getEvents().toList();
  var index = 0;
  for (final event in events) {
    await run('event ${index++}', () async => event.data);
    await run('event ${index - 1} again', () async => event.data);
  }

  // Ranges.
  answer(200, cat);
  await both('anyRange', api.getAnyRange, api.getAnyRangeWithResponse);
  answer(404, dog);
  try {
    await api.getAnyRange();
  } on GetAnyRange404Exception catch (e) {
    out['anyRange 404'] = show(e.body);
  }

  answer(204, '', null);
  await run('sendAnyRange', () async {
    await api.sendAnyRange(Cat(kind: 'tabby'));
    return sent;
  });
  await run('sendConcrete', () async {
    await api.sendConcrete(Cat(kind: 'tabby'));
    return sent;
  });
  answer(200, cat);
  await run('sendApplicationRange', () async {
    final received = await api.sendApplicationRange(Cat(kind: 'tabby'));
    return '${show(received)} / $sent';
  });

  for (final (key, text, type) in [
    ('textPlain', 'plain words', 'text/plain'),
    ('textNumber', '42', 'text/plain; charset=utf-8'),
    ('textQuoted', '"quoted"', 'text/plain'),
    ('textJson', '"unquoted"', 'application/json'),
    ('textEmpty', '', 'text/plain'),
  ]) {
    answer(200, text, type);
    await both(key, api.getTextRange, api.getTextRangeWithResponse);
  }
  for (final (key, text, type) in [
    ('textError', 'gone', 'text/plain'),
    ('jsonError', '"gone"', 'application/json'),
  ]) {
    answer(404, text, type);
    try {
      await api.getTextRange();
    } on GetTextRange404Exception catch (e) {
      out[key] = e.body;
    }
  }

  answer(200, 'raw', 'application/octet-stream');
  await run('binary', api.getBinary);
  await run('binaryRef', api.getBinaryRef);
  await run('binary31', api.getBinary31);
  await run('bareRange', api.getBareRange);
  await run('imageRange', api.getImageRange);
  await run('concrete', api.getConcrete);

  // JSON without a schema.
  answer(200, '[1,{"a":null}]');
  await run('schemaless', () async {
    final received = await api.sendSchemaless({'n': 1});
    return '${jsonEncode(received)} / $sent';
  });
  answer(400, '{"title":"no"}', 'application/problem+json');
  try {
    await api.sendSchemaless('x');
  } on SendSchemaless400Exception catch (e) {
    out['schemaless 400'] = jsonEncode(e.body);
  }
  answer(200, '"ok"', 'application/vnd.thing+json');
  await run('optional schemaless', () async {
    final received = await api.putSchemaless(body: [1]);
    return '$received / $sent';
  });

  await server.close(force: true);
  port.send(out);
}

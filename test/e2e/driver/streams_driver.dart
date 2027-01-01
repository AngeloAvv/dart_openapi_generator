// Driver of test/e2e/streams_e2e_test.dart. Copied next to the generated code
// and run in its own isolate: a local server writes each body in the chunks
// given, and what the generated client delivered is sent back.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dio/dio.dart';

import 'generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  late Future<void> Function(HttpRequest request) answer;
  server.listen((request) async {
    try {
      await answer(request);
    } catch (_) {
      // The client went away.
    }
  });
  final dio = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:${server.port}'));
  final api = ApiClient(transport: DioTransport(dio)).stream;
  final result = <String, Object?>{};
  var conflict = false;

  /// Writes [chunks], split where given, then ends the body.
  void body(List<List<int>> chunks, {int status = 200}) {
    answer = (request) async {
      final response =
          request.response
            ..statusCode = status
            ..bufferOutput = false
            ..headers.set('X-Channel', 'news');
      for (final chunk in chunks) {
        response.add(chunk);
        await response.flush();
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await response.close();
    };
  }

  void text(String value) => body([utf8.encode(value)]);

  String error(Object e) => switch (e) {
    ApiTransportException(:final kind) => 'transport ${kind.name}',
    ApiResponseException(:final statusCode) => '${e.runtimeType} $statusCode',
    ApiDecodingException(:final cause) => 'decoding ${cause.runtimeType}',
    _ => '${e.runtimeType}',
  };

  /// Every value and error of [stream], in order.
  Future<List<String>> all<T>(
    Stream<T> stream,
    Object? Function(T) show,
  ) async {
    final seen = <String>[];
    final done = Completer<void>();
    stream.listen(
      (value) => seen.add('${show(value)}'),
      onError: (Object e) => seen.add(error(e)),
      onDone: done.complete,
    );
    await done.future.timeout(const Duration(seconds: 5));
    return seen;
  }

  String event<T>(ApiServerSentEvent<T> e, Object? Function(T) show) =>
      '${e.event}|${e.id}|${e.retry?.inMilliseconds}|${show(e.data)}';

  // Every byte on its own: lines, CRLF pairs and characters are all split.
  const events =
      '\uFEFF: comment\r\n'
      'retry: 1500\r\n\r\n'
      'event: added\r\nid: 1\r\ndata: {"text":\r\ndata: "è"}\r\n\r\n'
      'data:{"text":"b"}\n\n'
      'event: empty\n\n'
      'id\ndata: {"text":"c"}\r\r'
      'data: {"text":"cut"}\n';
  body([
    for (final byte in utf8.encode(events)) [byte],
  ]);
  result['events'] = await all(
    api.watchEvents(),
    (e) => event(e, (m) => m.text),
  );

  text('data: {"text":"a"}\n\ndata: [DONE]\n\n');
  result['marker'] = await all(
    api.watchEvents().takeWhile((e) => e.rawData != '[DONE]'),
    (e) => e.data.text,
  );
  text('data: nope\n\ndata: {}\n\ndata: {"text":"a"}\n\n');
  result['badData'] = await all(
    api.watchEvents().map((e) => e.data),
    (m) => m.text,
  );
  text('data: {"text":"a"}\n\n');
  result['payloads'] = await all(
    api.watchPayloads(const Message(text: 'x')),
    (e) => e.data.text,
  );
  text('data: one\ndata: two\n\ndata:\n\n');
  result['texts'] = await all(api.watchTexts(), (e) => jsonEncode(e.data));
  text(
    'event: message\ndata: {"text":"a"}\n\n'
    'event: text\ndata: {"text":"b"}\n\n',
  );
  result['mixed'] = await all(
    api.watchMixed(),
    (e) => switch (e.data) {
      final Message message => 'message ${message.text}',
      WatchMixedResponseItemString(:final value) => 'text $value',
    },
  );
  String pet(Object data) => switch (data) {
    Cat(:final meows) => 'cat $meows',
    Dog(:final barks) => 'dog $barks',
    WatchPetsResponseItemInt(:final value) => 'count $value',
    WatchPetsResponseItemVariant3(:final at) => 'born $at',
    _ => '$data',
  };
  text(
    'event: cat\ndata: {"meows":true}\n\n'
    'event: puppy\ndata: {"barks":false}\n\n'
    'event: count\ndata: 3\n\n'
    'event: born\ndata: {"at":"now"}\n\n'
    'event: done\ndata: bye\n\n'
    'event: dog\ndata: {"barks":true}\n\n',
  );
  result['pets'] = await all(api.watchPets().map((e) => e.data), pet);
  text('data: {"barks":true}\n\ndata: {"meows":false}\n\n');
  result['unnamedPets'] = await all(api.watchUnnamedPets(), (e) => pet(e.data));
  text('data: {"barks":true}\n\ndata: {"meows":false}\n\n');
  result['directPets'] = await all(api.watchDirectPets(), (e) => pet(e.data));
  text(
    'event: gone\ndata: null\n\nevent: gone\ndata: {"at":"now"}\n\n'
    'event: cat\ndata: {"meows":true}\n\n',
  );
  result['nullablePets'] = await all(
    api.watchNullablePets().map((e) => e.data),
    (data) => switch (data) {
      null => 'null',
      WatchNullablePetsResponseItemVariant1(:final at) => 'gone $at',
      _ => pet(data),
    },
  );
  text('data: null\n\ndata: {"meows":true}\n\n');
  result['catOrNull'] = await all(
    api.watchCatOrNull().map((e) => e.data as Object?),
    (data) => data == null ? 'null' : pet(data),
  );
  text(
    'event: gone\ndata: null\n\nevent: dog\ndata: null\n\n'
    'event: dog\ndata: {"barks":true}\n\n'
    'event: gone\ndata: {"meows":true}\n\n',
  );
  result['petsOrNull'] = await all(
    api.watchPetsOrNull().map((e) => e.data as Object?),
    (data) => data == null ? 'null' : pet(data),
  );
  text(
    'event: kitty\ndata: {"meows":true}\n\n'
    'event: PuppyEvent\ndata: {"barks":true}\n\n',
  );
  result['mappedPets'] = await all(
    api.watchMappedPets().map((e) => e.data),
    pet,
  );
  text('data: high\n\n');
  result['levels'] = await all(api.watchLevels(), (e) => e.data.name);

  text('{"id":1,"kind":"a"}\n\n{"id":\n{"id":2}');
  result['lines'] = await all(
    api.exportLines(),
    (e) => '${e.id} ${e.kind?.toJson()}',
  );
  text('{"text":"a"}\r\n{"text":"b"}\r\n');
  result['ndjson'] = await all(api.exportNdjson(), (e) => e.text);
  text('1\n"a"\nnull\n[2]\n');
  result['untyped'] = await all(api.exportUntyped(), jsonEncode);
  text(
    '\u001e{"text":"a"}\n\u001e{\n"text": "b"\n}\n\u001e{"te\n'
    '\u001e{"text":"c"}\u001e{"text":"d"}\n',
  );
  result['sequence'] = await all(api.exportSequence(), (e) => e.text);
  text('\u001e1\n\u001e12\u001etrue\u001e"a"\u001e[2]\u001e3 \u001enull');
  result['scalars'] = await all(api.exportScalars(), jsonEncode);
  text('1\n2\n');
  result['wrapped'] = await all(api.exportWrapped(), (e) => e);
  text('{"id":1}\n');
  result['sdkNames'] = await all(api.exportSdkNames(), (e) => e.id);
  text('1\n2\n');
  result['jsonItems'] = await all(api.exportJsonItems(), (e) => e);
  text('a\n\n{b\n');
  result['log'] = await all(api.readLog(), (e) => '<$e>');
  body([]);
  result['empty'] = await all(api.exportLines(), (e) => e);

  // One method per media type, sharing the declared errors.
  text('data: {"text":"a"}\n\n');
  result['bothEvents'] = await all(
    api.readBothEventStream(),
    (e) => e.data.text,
  );
  text('{"id":1}\n');
  result['bothLines'] = await all(api.readBothJsonl(), (e) => e.id);
  answer = (request) async {
    request.response
      ..statusCode = request.uri.path == '/both' && conflict ? 409 : 200
      ..headers.contentType = ContentType.json
      ..write(conflict ? '{"reason":"busy"}' : '{"text":"json"}');
    await request.response.close();
  };
  result['bothJson'] = (await api.readBoth()).text;
  conflict = true;
  final reasons = <String>[];
  for (final call in <Future<Object?> Function()>[
    api.readBoth,
    () => api.readBothEventStream().first,
  ]) {
    try {
      await call();
    } on ReadBoth409Exception catch (e) {
      reasons.add(e.body.reason);
    }
  }
  result['bothErrors'] = reasons;

  // Request.
  final accepted = <String?>[];
  var requests = 0;
  answer = (request) async {
    requests++;
    accepted.add(
      '${request.headers.value('accept')} ${request.headers.value('x-trace')} '
      '${request.uri.query}',
    );
    await request.response.close();
  };
  final idle = api.watchEvents(xTrace: 't', token: 'k', receiveTimeout2: 3);
  await Future<void>.delayed(const Duration(milliseconds: 50));
  result['requestsBeforeListen'] = requests;
  await idle.drain<void>();
  await api.watchEvents(headers: {'accept': 'x/y'}).drain<void>();
  result['accepted'] = accepted;

  // The first item arrives while the response is still open.
  Completer<void>? closed;
  void open(String first) {
    final gone = closed = Completer<void>();
    answer = (request) async {
      final socket = await request.response.detachSocket(writeHeaders: false);
      socket.listen((_) {}, onDone: gone.complete, onError: (_) {});
      socket.write('HTTP/1.1 200 OK\r\nX-Channel: news\r\n\r\n$first');
      await socket.flush();
    };
  }

  Future<String> isClosed() => closed!.future
      .then((_) => 'closed')
      .timeout(const Duration(seconds: 3), onTimeout: () => 'open');

  open('data: {"text":"live"}\n\n');
  result['first'] = (await api.watchEvents().first).data.text;
  result['firstClosed'] = await isClosed();
  open('\u001e{"text":"live"}\n');
  result['firstOfSequence'] = (await api.exportSequence().first).text;

  open('data: {"text":"live"}\n\n');
  final shared = ApiCancelToken();
  final arrived = Completer<void>();
  final subscription = api
      .watchEvents(cancelToken: shared)
      .listen((_) => arrived.complete());
  await arrived.future;
  await subscription.cancel();
  result['cancelled'] = await isClosed();
  result['sharedToken'] = shared.isCancelled;

  open('data: {"text":"live"}\n\n');
  final token = ApiCancelToken();
  result['token'] = await all(api.watchEvents(cancelToken: token), (e) {
    scheduleMicrotask(() => token.cancel('enough'));
    return e.data.text;
  });
  result['tokenClosed'] = await isClosed();
  result['cancelledBefore'] = await all(
    api.watchEvents(cancelToken: token),
    (e) => e,
  );

  // Cancelled before the server answers.
  final reached = Completer<void>();
  final gone = closed = Completer<void>();
  answer = (request) async {
    final socket = await request.response.detachSocket(writeHeaders: false);
    socket.listen((_) {}, onDone: gone.complete, onError: (_) {});
    reached.complete();
  };
  final pending = api.watchEvents().listen((_) {});
  await reached.future;
  await pending.cancel();
  result['pending'] = await isClosed();

  // Cancelled while the body of a rejected response is read.
  final rejected = Completer<void>();
  answer = (request) async {
    final socket = await request.response.detachSocket(writeHeaders: false);
    socket.listen((_) {}, onError: (_) {});
    socket.write('HTTP/1.1 409 Conflict\r\n\r\n{"reason":');
    await socket.flush();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    rejected.complete();
  };
  final rejectedToken = ApiCancelToken();
  unawaited(rejected.future.then((_) => rejectedToken.cancel()));
  result['cancelledError'] = await all(
    api.watchEvents(cancelToken: rejectedToken),
    (e) => e,
  );

  // The receive timeout of the client does not end a quiet stream.
  dio.options.receiveTimeout = const Duration(milliseconds: 100);
  answer = (request) async {
    request.response.bufferOutput = false;
    request.response.write('data: {"text":"a"}\n\n');
    await request.response.flush();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    request.response.write('data: {"text":"b"}\n\n');
    await request.response.close();
  };
  result['quiet'] = await all(api.watchEvents(), (e) => e.data.text);
  result['clientTimeout'] = await all(
    api.watchEvents(receiveTimeout: null),
    (e) => e.data.text,
  );
  dio.options.receiveTimeout = null;

  // A connection lost halfway.
  answer = (request) async {
    final socket = await request.response.detachSocket(writeHeaders: false);
    socket.write('HTTP/1.1 200 OK\r\nContent-Length: 99\r\n\r\n{"id":1}\n');
    await socket.flush();
    await socket.close();
  };
  result['lost'] = await all(api.exportLines(), (e) => e.id);

  // Errors and the twin.
  body([utf8.encode('{"reason":'), utf8.encode('"busy"}')], status: 409);
  try {
    await api.watchEvents().first;
  } on WatchEvents409Exception catch (e) {
    result['conflict'] =
        '${e.body.reason} ${utf8.decode(e.rawBody as List<int>)}';
  }
  body([utf8.encode('down')], status: 503);
  result['down'] = await all(api.watchEvents(), (e) => e);
  text('data: {"text":"a"}\n\n');
  final twin = await api.watchEventsWithResponse();
  result['twin'] =
      '${twin.statusCode} ${twin.typedHeaders.xChannel} '
      '${await twin.data.map((e) => e.data.text).toList()}';

  await server.close(force: true);
  port.send(result);
}

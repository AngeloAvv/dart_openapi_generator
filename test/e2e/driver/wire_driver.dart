// Driver of test/e2e/wire_e2e_test.dart. Copied next to the code generated from
// wire.yaml, with each HTTP client in turn, and run in its own isolate against a
// local server. It names no client: what it sends back must not depend on it.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'generated/generated.dart';

final requests = <String>[];

/// Completes when the client has closed the connection of a hanging response.
final closed = <String, Completer<void>>{};

Future<void> serve(HttpRequest request) async {
  final body = latin1.decode(await request.expand((chunk) => chunk).toList());
  final boundary = request.headers.contentType?.parameters['boundary'];
  String masked(String text) =>
      boundary == null ? text : text.replaceAll(boundary, '<boundary>');
  final headers = [
    for (final name in [
      'accept',
      'authorization',
      'content-type',
      'cookie',
      'x-list',
      'x-extra',
    ])
      if (request.headers.value(name) case final value?) '$name=$value',
  ];
  requests.add(
    masked(
      [
        '${request.method} ${request.uri}',
        ...headers,
        if (body.isNotEmpty) ...[
          // The length is right when the whole body arrived with it.
          'sized=${request.contentLength - body.length}',
          body,
        ],
      ].join('\n'),
    ),
  );

  final response = request.response;
  final json = ContentType('application', 'json');
  switch (request.uri.path) {
    case '/v1/plain':
      response.headers.contentType = ContentType.text;
      response.write('caffè');
    case '/v1/bytes':
      response.headers.contentType = ContentType.binary;
      response.add([0, 255, 10]);
    case '/v1/respond/headers':
      response.headers
        ..contentType = json
        ..add('x-values', 'a')
        ..add('x-values', 'b')
        ..add('set-cookie', 'a=1; Expires=Wed, 21 Oct 2026 07:28:00 GMT')
        ..add('set-cookie', 'b=2');
      response.write('{"id":"1"}');
    case '/v1/respond/missing' || '/v1/events/missing':
      response.statusCode = 404;
      response.headers.contentType = json;
      response.write('{"reason":"gone"}');
    case '/v1/respond/malformed':
      response.headers.contentType = json;
      response.write('{"id":');
    case '/v1/respond/empty':
      response.headers.contentType = json;
    case '/v1/respond/redirect':
      await response.redirect(Uri.parse('/v1/respond/target'));
      return;
    case '/v1/respond/target':
      response.headers.contentType = json;
      response.write('{"id":"target"}');
    case '/v1/respond/never':
      // No answer until the client gives up.
      response.done.ignore();
      await closed.putIfAbsent('never', Completer.new).future;
      return;
    case '/v1/respond/partial':
      // The connection is lost in the middle of the body.
      final socket = await response.detachSocket(writeHeaders: false);
      socket.write(
        'HTTP/1.1 200 OK\r\ncontent-type: application/json\r\n'
        'content-length: 100\r\n\r\n{"id":',
      );
      await socket.flush();
      socket.destroy();
      return;
    case '/v1/events/three':
      response.headers.contentType = ContentType('text', 'event-stream');
      response.write('data: 1\n\ndata: 2\n\ndata: 3\n\n');
    case '/v1/events/open' || '/v1/events/stalled':
      // Written by hand, to see the client close the connection.
      final socket = await response.detachSocket(writeHeaders: false);
      socket.write(
        request.uri.path.endsWith('open')
            ? 'HTTP/1.1 200 OK\r\ncontent-type: text/event-stream\r\n\r\n'
                'data: 1\n\n'
            // Rejected, and its body never ends.
            : 'HTTP/1.1 404 Not Found\r\ncontent-type: application/json\r\n'
                'content-length: 100\r\n\r\n{',
      );
      final done = closed['open'] = Completer<void>();
      socket.listen(
        (_) {},
        onError: (_) {},
        onDone: () {
          socket.destroy();
          if (!done.isCompleted) done.complete();
        },
      );
      socket.done.ignore();
      return;
    default:
      if (request.method == 'GET') {
        response.headers.contentType = json;
        response.write('{"id":"1","name":"n"}');
      } else {
        response.statusCode = 204;
      }
  }
  await response.close();
}

/// What [run] ends with, without the error of the client, which is its own.
Future<String> outcome(Future<Object?> Function() run) async {
  try {
    final value = await run();
    return 'ok ${value is Item ? value.toJson() : value}';
  } on ApiResponseException catch (e) {
    return '${e.runtimeType} ${e.statusCode} ${e.method} ${e.uri.path} '
        '${e.rawBody is Uint8List ? 'bytes' : e.rawBody}';
  } on ApiTransportException catch (e) {
    return '${e.kind.name} ${e.method} ${e.uri.path}';
  } catch (e) {
    return '${e.runtimeType}';
  }
}

Future<void> main(List<String> args, SendPort port) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen(serve);
  final base = 'http://127.0.0.1:${server.port}/v1';
  final wire = ApiClient(baseUrl: base).wire;
  final result = <String, Object?>{'requests': requests};
  const item = Item(id: '1', name: 'è "q"');

  await wire.getItem(
    'a/b c',
    q: 'x y&z=è',
    n: 1.5,
    multi: ['a', 'b c'],
    csv: ['a', 'b,c'],
    ssv: ['a', 'b c'],
    pipes: ['a', 'b|c'],
    deep: {'k[0]': 'v w'},
    raw: 'a/b:c',
    xList: [1, 2],
    session: 's 1',
    headers: {'X-Extra': 1, 'x-none': null},
  );
  await wire.getItem('1', multi: [], csv: []);
  await ApiClient(baseUrl: '$base/').wire.getItem('1', raw: 'http://a//b');
  await wire.sendJson(item);
  await wire.sendJsonVndItemJson(item);
  await wire.sendString('text');
  await wire.sendForm(
    SendFormRequest(
      name: 'a b+è',
      tags: ['x', 'y&z'],
      joined: ['1', '2,3'],
      owner: SendFormRequestOwner(city: 'L A'),
    ),
  );
  final upload = SendMultipartRequest(
    title: 'è',
    file: ApiMultipartFile.fromStream(
      () => Stream.fromIterable([
        [1, 2],
        [3],
      ]),
      3,
      filename: 'a"b',
      contentType: 'image/png',
      headers: {
        'x-part': ['1'],
      },
    ),
    meta: item,
  );
  await wire.sendMultipart(upload);
  await wire.sendMultipart(upload);
  await wire.sendBinary('tèxt');
  await wire.sendBinary(Uint8List.fromList([1, 2]), contentType: 'image/png');
  await wire.sendBinary(
    Stream<List<int>>.fromIterable([
      [1],
      [2, 3],
    ]),
    headers: {'content-length': '3'},
  );
  await wire.sendBinary({'a': 1}, contentType: 'application/json');

  // Progress: the totals, and that the counts get there.
  final progress = <String>[];
  var last = 0;
  await wire.sendBinary(
    Uint8List(20000),
    onSendProgress: (count, total) {
      if (count < last) progress.add('back');
      last = count;
      if (count == total) progress.add('sent $total');
    },
  );
  requests.removeLast();
  await wire.getText(
    onReceiveProgress: (count, total) => progress.add('received $count $total'),
  );
  result['progress'] = progress;

  result['text'] = await outcome(wire.getText);
  result['bytes'] = await outcome(wire.getBytes);
  final response = await wire.respondWithResponse('headers');
  result['headers'] = [
    response.statusCode,
    response.headers['set-cookie'],
    response.headers['content-type'],
    response.typedHeaders.xValues,
  ];
  for (final how in ['missing', 'malformed', 'empty', 'redirect', 'partial']) {
    result[how] = await outcome(() => wire.respond(how));
  }
  result['accepted'] = await outcome(
    () => wire.respond('missing', validateStatus: (status) => true),
  );
  result['rejected'] = await outcome(
    () => wire.respond('target', validateStatus: (status) => false),
  );

  // Timeouts and cancellation.
  result['timeout'] = await outcome(
    () => ApiClient(
      baseUrl: base,
      receiveTimeout: const Duration(milliseconds: 200),
    ).wire.respond('never'),
  );
  final token = ApiCancelToken();
  Timer(const Duration(milliseconds: 200), () => token.cancel('enough'));
  result['cancelled'] = await outcome(
    () => wire.respond('never', cancelToken: token),
  );
  result['cancelledBefore'] = await outcome(
    () => wire.respond('never', cancelToken: token),
  );
  closed['never']!.complete();
  final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final unused = free.port;
  await free.close();
  result['refused'] = await outcome(
    () => ApiClient(baseUrl: 'http://127.0.0.1:$unused').wire.respond('x'),
  );

  // Streams.
  result['events'] = await outcome(
    () => wire.events('three').map((e) => e.data).toList(),
  );
  result['eventsMissing'] = await outcome(
    () => wire.events('missing').toList(),
  );
  Future<String> closes(Future<void> Function() run) async {
    await run();
    return closed['open']!.future
        .then((_) => 'closed')
        .timeout(const Duration(seconds: 5), onTimeout: () => 'left open');
  }

  result['eventsCancelled'] = await closes(() => wire.events('open').first);
  final streamToken = ApiCancelToken();
  String? ended;
  result['eventsToken'] = await closes(() async {
    ended = await outcome(
      () => wire
          .events('open', cancelToken: streamToken)
          .forEach((_) => streamToken.cancel()),
    );
  });
  result['eventsTokenError'] = ended;
  result['eventsTimeout'] = await outcome(
    () =>
        wire
            .events('open', receiveTimeout: const Duration(milliseconds: 200))
            .drain<void>(),
  );
  // The status is reported even though the body could not be read.
  try {
    await wire
        .events('stalled', receiveTimeout: const Duration(milliseconds: 200))
        .drain<void>();
  } on ApiResponseException catch (e) {
    result['eventsStalled'] = e.statusCode;
  } on ApiTransportException catch (e) {
    result['eventsStalled'] = e.kind.name;
  }
  // A connection nobody listened to.
  final unread = ApiCancelToken();
  final twin = await wire.eventsWithResponse('open', cancelToken: unread);
  result['eventsUnread'] = await closes(() async => unread.cancel());
  result['eventsUnreadError'] = await outcome(twin.data.toList);

  port.send(result);
  await server.close(force: true);
}

import 'dart:io';

import 'package:dart_openapi_generator/src/http_client_type.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// The same calls, through each HTTP client, against a local server (see
/// `driver/wire_driver.dart`).
void main() {
  final results = <HttpClientType, Map<String, Object?>>{};
  final generated = <HttpClientType, Map<String, String>>{};

  setUpAll(() async {
    await Future.wait([
      for (final client in HttpClientType.values)
        () async {
          final files =
              (await generateFixture('wire.yaml', httpClient: client)).files;
          generated[client] = files;
          results[client] = Map<String, Object?>.from(
            await runGeneratedDriver(files, 'wire_driver.dart') as Map,
          );
        }(),
    ]);
  });

  test('every client sends the same requests', () {
    final requests = results[HttpClientType.dio]!['requests'] as List;
    expect(results[HttpClientType.http]!['requests'], requests);
    expect(
      requests.first,
      'GET /v1/items/a%2Fb%20c?raw=a/b:c&q=x+y%26z%3D%C3%A8&n=1.5'
      '&multi=a&multi=b+c&csv=a,b%2Cc&ssv=a%20b+c&pipes=a%7Cb%7Cc'
      '&deep%5Bk%5B0%5D%5D=v+w\n'
      'cookie=session=s%201\n'
      'x-list=1,2\n'
      'x-extra=1',
    );
  });

  for (final client in HttpClientType.values) {
    test('${client.name} reads the responses', () {
      expect({...results[client]!}..remove('requests'), {
        'progress': ['sent 20000', 'received 6 -1'],
        'text': 'ok caffè',
        'bytes': 'ok [0, 255, 10]',
        'headers': [
          200,
          ['a=1; Expires=Wed, 21 Oct 2026 07:28:00 GMT', 'b=2'],
          ['application/json'],
          ['a', 'b'],
        ],
        'missing':
            'Respond404Exception 404 GET /v1/respond/missing {reason: gone}',
        'malformed': 'unknown GET /v1/respond/malformed',
        'empty': 'ApiDecodingException',
        'redirect': 'ok {id: target}',
        // Dio does not tell a connection lost in the middle of a body.
        'partial':
            '${client == HttpClientType.dio ? 'unknown' : 'connection'} '
            'GET /v1/respond/partial',
        'accepted': 'ok {}',
        'rejected':
            'ApiResponseException 200 GET /v1/respond/target {id: target}',
        'timeout': 'timeout GET /v1/respond/never',
        'cancelled': 'cancelled GET /v1/respond/never',
        'cancelledBefore': 'cancelled GET /v1/respond/never',
        'refused': 'connection GET /respond/x',
        'events': 'ok [1, 2, 3]',
        'eventsMissing': 'Events404Exception 404 GET /v1/events/missing bytes',
        'eventsCancelled': 'closed',
        'eventsToken': 'closed',
        'eventsTokenError': 'cancelled GET /v1/events/open',
        'eventsTimeout': 'timeout GET /v1/events/open',
        'eventsStalled': 404,
        'eventsUnread': 'closed',
        'eventsUnreadError': 'cancelled GET /v1/events/open',
      });
    });
  }

  test('only the transport depends on the client', () {
    final dio = generated[HttpClientType.dio]!;
    final http = generated[HttpClientType.http]!;
    expect(dio.keys.toSet().difference(http.keys.toSet()), {
      'dio_transport.dart',
    });
    expect(http.keys.toSet().difference(dio.keys.toSet()), {
      'http_transport.dart',
      'http_platform_io.dart',
      'http_platform_stub.dart',
    });
    expect(
      [
        for (final key in dio.keys)
          if (http.containsKey(key) && http[key] != dio[key]) key,
      ],
      ['api_client.dart', 'generated.dart'],
    );
    expect(http.values.join(), isNot(contains('package:dio')));
    expect(dio.values.join(), isNot(contains('package:http')));
    // The two are alternatives: a barrel exporting both would not compile.
    expect(http['generated.dart'], isNot(contains('http_platform')));
  });

  test('the http transport takes any client', () async {
    expect(
      await runGeneratedSource(generated[HttpClientType.http]!, r"""
import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final result = <String>[];
  Future<void> run(
    Future<http.Response> Function(http.Request request) answer, {
    ApiCancelToken? token,
    Duration? timeout,
  }) async {
    final wire = ApiClient(
      transport: HttpTransport(
        MockClient(answer),
        baseUrl: 'https://api.test/v1/',
        receiveTimeout: timeout,
      ),
    ).wire;
    try {
      final item = await wire.respond('x', cancelToken: token);
      result.add('ok ${item.id}');
    } on ApiTransportException catch (e) {
      result.add('${e.kind.name} ${e.cause.runtimeType}');
    }
  }

  await run((request) async {
    result.add('${request.method} ${request.url}');
    return http.Response('{"id":"1"}', 200,
        headers: {'content-type': 'application/json; charset=utf-8'});
  });
  // A client that does not support aborting a request.
  await run((_) => Completer<http.Response>().future,
      timeout: const Duration(milliseconds: 50));
  final token = ApiCancelToken();
  Timer(const Duration(milliseconds: 50), () => token.cancel('enough'));
  await run((_) => Completer<http.Response>().future, token: token);
  // Nobody is left to read a response when its status cannot be validated, and
  // a cancelled subscription aborts the request.
  final aborted = Completer<void>();
  var discarded = false;
  final streaming = ApiClient(
    transport: HttpTransport(
      MockClient.streaming((request, _) async {
        (request as http.Abortable).abortTrigger!.then((_) => aborted.complete());
        final body = StreamController<List<int>>(
          onCancel: () => discarded = true,
        )..add('data: 1\n\n'.codeUnits);
        return http.StreamedResponse(body.stream, 200);
      }),
      baseUrl: 'https://api.test',
    ),
  ).wire;
  try {
    await streaming
        .events('x', validateStatus: (_) => throw StateError('invalid'))
        .drain<void>();
  } on ApiTransportException catch (e) {
    result.add('${e.kind.name} ${e.cause.runtimeType} discarded: $discarded');
  }
  await streaming.events('x').first;
  await aborted.future.timeout(const Duration(seconds: 2));
  result.add('aborted');
  // What the platform tells of an error.
  for (final error in <Object>[
    http.ClientException('lost'),
    const SocketException('HTTP connection timed out after 0:00:01'),
    const SocketException('refused'),
    const HandshakeException(
      'Handshake error in client',
      OSError('CERTIFICATE_VERIFY_FAILED: self signed certificate', 0),
    ),
    const HandshakeException('Connection terminated during handshake'),
    StateError('other'),
  ]) {
    await run((_) async => throw error);
  }
  port.send(result);
}
"""),
      [
        'GET https://api.test/v1/respond/x',
        'ok 1',
        'timeout TimeoutException',
        'cancelled String',
        'unknown StateError discarded: true',
        'aborted',
        'connection ClientException',
        'timeout SocketException',
        'connection SocketException',
        'badCertificate HandshakeException',
        'connection HandshakeException',
        'unknown StateError',
      ],
    );
  });

  test('the http transport compiles for the web', () async {
    // Under this package, for its dependencies to be resolved.
    final tool = Directory(p.join('.dart_tool'))..createSync();
    final dir = tool.createTempSync('wire_web');
    addTearDown(() => dir.deleteSync(recursive: true));
    for (final MapEntry(:key, :value)
        in generated[HttpClientType.http]!.entries) {
      File(p.join(dir.path, key))
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
    }
    final main = File(p.join(dir.path, 'main.dart'))..writeAsStringSync('''
import 'generated.dart';

Future<void> main() async =>
    print(await ApiClient(baseUrl: '/api').wire.respond('x'));
''');
    final compiled = await Process.run(Platform.resolvedExecutable, [
      'compile',
      'js',
      '-O0',
      '-o',
      p.join(dir.path, 'main.js'),
      main.path,
    ]);
    expect(compiled.exitCode, 0, reason: '${compiled.stdout}');
  });
}

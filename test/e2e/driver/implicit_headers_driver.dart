// Driver of test/e2e/implicit_headers_e2e_test.dart. Copied next to the code
// generated from implicit_headers.yaml, with each HTTP client in turn, and run
// in its own isolate against a local server.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  late HttpRequest received;
  var sent = '';
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    received = request;
    sent = await utf8.decodeStream(request);
    final response = request.response;
    if (request.uri.path == '/events') {
      response.headers.set('content-type', 'application/jsonl');
      response.write('"a"\n');
    } else {
      response.statusCode = 204;
    }
    await response.close();
  });

  var tokens = 0;
  final client = ApiClient(
    baseUrl: 'http://127.0.0.1:${server.port}',
    interceptors: [
      ApiClient.bearerAuth('token'),
      ApiClient.basicAuth('user', 'pass'),
      ApiClient.oauth2Auth((scopes) async {
        tokens++;
        return 'oauth';
      }),
      ApiClient.apiKeyAuth('secret'),
    ],
  );
  final api = client.default_;
  final out = <String, Object?>{};

  /// Every value of the header [name] received, so duplicates show.
  String? all(String name) => received.headers[name]?.join(' | ');

  Future<void> run(String key, Future<Object?> Function() call) async {
    try {
      await call();
      out[key] = {
        for (final name in ['accept', 'content-type', 'authorization'])
          name: all(name),
        'x-api-key': all('x-api-key'),
        'query': received.uri.query,
        'cookie': all('cookie'),
        'body': sent,
      };
    } catch (error) {
      out[key] = 'unexpected $error';
    }
  }

  final body = SendJsonRequest(a: 'b');
  await run('omitted', () => api.sendJson(body));
  await run(
    'passed',
    () => api.sendJson(
      body,
      accept: 'text/csv',
      contentType: 'application/vnd.example+json',
      authorization: 'Custom abc',
    ),
  );
  // A JSON body stays JSON under a type that is not a JSON one.
  await run('passed text', () => api.sendJson(body, contentType: 'text/plain'));
  await run(
    'headers argument',
    () => api.sendJson(
      body,
      accept: 'text/csv',
      headers: {
        'accept': 'text/html',
        'authorization': 'Custom def',
        'CONTENT-type': 'application/json; v=2',
      },
    ),
  );
  await run(
    'form',
    () => api.sendForm(
      SendFormRequest(a: 'b'),
      contentType: 'application/x-www-form-urlencoded; charset=utf-8',
    ),
  );
  // A form stays a form under a type that is not the one of forms.
  await run(
    'form as json',
    () =>
        api.sendForm(SendFormRequest(a: 'b'), contentType: 'application/json'),
  );
  final parts = SendMultipartRequest(a: 'b');
  await run('multipart', () => api.sendMultipart(parts));
  await run(
    'multipart mixed',
    () => api.sendMultipart(parts, contentType: 'multipart/mixed'),
  );
  await run(
    'multipart form-data',
    () => api.sendMultipart(parts, contentType: 'multipart/form-data'),
  );
  await run(
    'multipart parameter',
    () => api.sendMultipart(
      parts,
      contentType: 'multipart/form-data; charset=utf-8',
    ),
  );
  // One that cannot be used gives way to the type of the form.
  await run(
    'multipart boundary',
    () => api.sendMultipart(parts, contentType: 'multipart/mixed; boundary=x'),
  );
  await run(
    'multipart other',
    () => api.sendMultipart(parts, contentType: 'application/json'),
  );
  await run('stream', () => api.getEvents().drain<void>());
  await run(
    'stream passed',
    () => api.getEvents(accept: 'application/x-ndjson').drain<void>(),
  );
  await run('basic', () => api.getBasic());
  await run('basic passed', () => api.getBasic(authorization: 'Custom ghi'));
  await run('oauth', () => api.getOauth());
  await run(
    'oauth passed',
    () => api.getOauth(headers: {'authorization': 'Custom jkl'}),
  );
  out['tokens'] = tokens;
  await run(
    'key',
    () => api.getKey(headers: {'x-api-key': 'mine', 'Authorization': 'Own'}),
  );
  await run(
    'elsewhere',
    () => api.getElsewhere(accept: 'q', authorization: 'c'),
  );

  // An API key in the `Authorization` header keeps one already there too.
  final keyed =
      ApiClient(
        baseUrl: 'http://127.0.0.1:${server.port}',
        interceptors: [
          ApiClient.apiKeyAuth('the key', headerName: 'authorization'),
        ],
      ).default_;
  await run('key as authorization', () => keyed.getKey());
  await run(
    'key as authorization passed',
    () => keyed.getKey(headers: {'AUTHORIZATION': 'Custom mno'}),
  );

  // Of two interceptors writing `Authorization`, the first wins.
  final twice =
      ApiClient(
        baseUrl: 'http://127.0.0.1:${server.port}',
        interceptors: [
          ApiClient.bearerAuth('first'),
          ApiClient.bearerAuth('second'),
        ],
      ).default_;
  await run('two interceptors', () => twice.sendJson(body));

  // Sending a request again leaves the type it was given as it was.
  final retried =
      ApiClient(
        baseUrl: 'http://127.0.0.1:${server.port}',
        interceptors: [
          ApiInterceptor.from((request, next) async {
            await next(request);
            return next(request);
          }),
        ],
      ).default_;
  await run(
    'multipart again',
    () => retried.sendMultipart(parts, contentType: 'multipart/mixed'),
  );

  await server.close(force: true);
  port.send(out);
}

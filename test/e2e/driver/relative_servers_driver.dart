// Driver of test/e2e/relative_servers_e2e_test.dart. Copied next to the code
// generated from relative_servers.yaml, with each HTTP client in turn (the
// test names the transport), and run in its own isolate against a local
// server.
import 'dart:io';
import 'dart:isolate';

import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  var received = '';
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    received = '${request.uri}';
    request.response.statusCode = 204;
    await request.response.close();
  });
  final origin = 'http://127.0.0.1:${server.port}';
  final out = <String, String>{};

  /// What `resolve` and `send` make of each operation under [base].
  Future<void> run(String base, {required bool send}) async {
    final transport = DioTransport.create(baseUrl: base);
    late Uri resolved;
    var isLocal = true;
    final api =
        ApiClient(
          transport: transport,
          interceptors: [
            ApiInterceptor.from((request, next) {
              // A copy keeps the server.
              final copy = request.withHeader('x-copy', '1');
              resolved = transport.resolve(copy);
              // Only what stays on the local server is sent.
              isLocal = send && resolved.host == '127.0.0.1';
              if (!isLocal) throw StateError('not sent');
              return next(copy);
            }),
          ],
        ).default_;
    final calls = <String, Future<void> Function()>{
      'none': api.none,
      'root': () => api.rootRelative('a/b', q: 'x y', r: 'c//d:e'),
      'bare': api.bare,
      'dot': api.dot,
      'up': api.up,
      'slash': api.slash,
      'variable': api.variable,
      'network': api.network,
      'absolute': api.absolute,
    };
    for (final MapEntry(:key, :value) in calls.entries) {
      final label = '${base.replaceFirst(origin, '')} $key';
      received = '';
      try {
        await value();
      } on ApiException catch (e) {
        if (isLocal) out['$label error'] = '$e';
      }
      out['$label resolved'] = '$resolved'.replaceFirst(origin, '');
      if (isLocal) out['$label sent'] = received;
    }
  }

  await run('$origin/v1', send: true);
  await run('$origin/v1/', send: true);
  // A relative or empty base URL, as in a browser.
  for (final base in ['', '/api', '/api/']) {
    try {
      await run(base, send: false);
    } catch (error) {
      // Dio takes no relative base URL outside a browser.
      out['$base error'] = '${error.runtimeType}';
    }
  }

  // The interceptor of the CHANGELOG, for a reverse proxy under `/proxy`.
  final transport = DioTransport.create(baseUrl: '$origin/proxy/v1');
  late Uri resolved;
  final api =
      ApiClient(
        transport: transport,
        interceptors: [
          ApiInterceptor.from(
            (request, next) => next(switch (request.server) {
              final server?
                  when server.startsWith('/') && !server.startsWith('//') =>
                request.copyWith(server: '/proxy$server'),
              _ => request,
            }),
          ),
          ApiInterceptor.from((request, next) {
            resolved = transport.resolve(request);
            throw StateError('not sent');
          }),
        ],
      ).default_;
  for (final MapEntry(:key, :value)
      in {
        'root': () => api.rootRelative('a/b', q: 'x y', r: 'c//d:e'),
        'network': api.network,
        'none': api.none,
      }.entries) {
    try {
      await value();
    } on ApiException catch (_) {}
    out['proxy $key'] = '$resolved'.replaceFirst(origin, '');
  }

  await server.close(force: true);
  port.send(out);
}

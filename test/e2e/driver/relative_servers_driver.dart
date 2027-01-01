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
    final api =
        ApiClient(
          transport: transport,
          interceptors: [
            ApiInterceptor.from((request, next) {
              // A copy keeps the server.
              final copy = request.withHeader('x-copy', '1');
              resolved = transport.resolve(copy);
              if (!send) throw StateError('not sent');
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
      // Only what stays on the local server is sent.
      final isSent = send && key != 'network' && key != 'absolute';
      final label = '${base.replaceFirst(origin, '')} $key';
      received = '';
      try {
        await value();
      } on ApiException catch (e) {
        if (isSent) out['$label error'] = '$e';
      }
      out['$label resolved'] = '$resolved'.replaceFirst(origin, '');
      if (isSent) out['$label sent'] = received;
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

  await server.close(force: true);
  port.send(out);
}

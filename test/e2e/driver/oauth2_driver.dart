// Driver of test/e2e/oauth2_security_e2e_test.dart. Not analyzed in place:
// the test copies it next to the code generated from oauth2_security.yaml,
// then runs it in its own isolate. It installs the OAuth2 helper for three
// schemes, calls each operation, and sends what each request carried (and how
// the token providers were called) back to the test.
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'generated/generated.dart';

/// Records the credentials of every request and answers `204`.
class _RecordingAdapter implements HttpClientAdapter {
  final Map<String, Object?> seen = {};

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    seen[options.path] = {'authorization': options.headers['Authorization']};
    return ResponseBody.fromString('', 204);
  }

  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final adapter = _RecordingAdapter();
  final scopesAsked = <List<String>>[];
  final client = ApiClient(
    transport: DioTransport(
      Dio(BaseOptions(baseUrl: 'https://api.test'))
        ..httpClientAdapter = adapter,
    ),
    interceptors: [
      ApiClient.oauth2Auth((scopes) async {
        scopesAsked.add(scopes);
        // Asynchronous on purpose: a token that has to be refreshed.
        await Future<void>.delayed(const Duration(milliseconds: 5));
        return 'tok-${scopes.join('+')}';
      }),
      ApiClient.oauth2Auth((scopes) async => 'oidc-tok', scheme: 'oidc'),
      ApiClient.oauth2Auth(
        (scopes) async => throw StateError('refresh failed'),
        scheme: 'flaky',
      ),
    ],
  );

  await client.auth.login();
  await client.auth.getMe();
  await client.auth.createPost();
  await client.auth.getDrafts();
  await client.auth.getProfile();

  Object? failure;
  try {
    await client.auth.getBroken();
  } on ApiTransportException catch (error) {
    failure = error.cause is StateError;
  }

  port.send({
    'seen': adapter.seen,
    'scopes': scopesAsked,
    'failureIsProviderError': failure,
  });
}

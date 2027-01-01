// Driver of test/e2e/defaults_deprecated_e2e_test.dart, run next to the code
// generated from `defaults_deprecated.yaml`.
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'generated/generated.dart';

/// Records each request and answers `{}`, or nothing for a 204.
class Recorder implements HttpClientAdapter {
  final requests = <Map<String, Object?>>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bytes = <int>[
      if (requestStream != null)
        await for (final chunk in requestStream) ...chunk,
    ];
    requests.add({
      'query': options.uri.query,
      'mode': options.headers['X-Mode'],
      'cookie': options.headers['Cookie'],
      'body': utf8.decode(bytes, allowMalformed: true),
    });
    final json = options.method == 'GET';
    return ResponseBody.fromString(
      json ? '{"mustHave": 7}' : '',
      json ? 200 : 204,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final recorder = Recorder();
  final client = ApiClient(
    transport: DioTransport(
      Dio(BaseOptions(baseUrl: 'http://localhost'))
        ..httpClientAdapter = recorder,
    ),
  );
  final api = client.default_;

  await api.listItems(q: 'a');
  await api.listItems(
    q: 'b',
    limit: null,
    ratio: null,
    priority: null,
    tags: null,
    xMode: null,
    theme: null,
    legacy: null,
  );
  await api.sendForm(Form().copyWith(count: 4));
  await api.sendFormForm(Form(note: null));
  await api.sendOptionalForm(body: Form(note: null));
  await api.sendOptionalForm();
  await api.upload(Upload(note: null));
  await api.upload(Upload());

  final empty = Settings.fromJson({'mustHave': 1});
  final nulls = Settings.fromJson({
    for (final key in empty.toJson().keys) key: null,
    'mustHave': 1,
  });
  final given = Settings.fromJson({
    'mustHave': 1,
    'pageSize': 3,
    'priority': 'low',
    'nickname': 'me',
    'names': <Object?>[],
    'serverId': 'abc',
  });
  final built = Settings(mustHave: 1);
  final filled = nulls.copyWith(
    nickname: 'anon',
    retries: 3,
    since: empty.since,
    range: empty.range,
  );

  // As text: the constant maps of the defaults do not cross isolates.
  port.send(
    jsonEncode({
      'requests': recorder.requests,
      'empty': empty.toJson(),
      'nulls': nulls.toJson(),
      'given': given.toJson(),
      'built': built.toJson(),
      'serverIds': [empty.serverId, given.serverId, built.serverId],
      'since': [empty.since?.toIso8601String(), built.since?.toIso8601String()],
      'range': [empty.range?.from, empty.range?.to, built.range?.from],
      // Only what has no constant differs after explicit nulls.
      'equal': empty == filled && empty.hashCode == filled.hashCode,
      'cleared': built.copyWith(nickname: null).toJson()['nickname'],
      'kept': built.copyWith(pageSize: null).pageSize,
      'extended': Extended.fromJson({}).size,
      'holder': Holder.fromJson({}).color.toJson(),
    }),
  );
}

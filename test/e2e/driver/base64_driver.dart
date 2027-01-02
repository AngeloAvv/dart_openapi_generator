// Driver of test/e2e/base64_strings_e2e_test.dart. Copied next to the code
// generated from base64_strings.yaml, with each HTTP client in turn, and run
// in its own isolate against a local server.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'generated/generated.dart';

int status = 200;
String body = '';
String contentType = 'application/json';
Map<String, String> answerHeaders = const {};

/// What the last request sent.
late HttpRequest received;
String sent = '';

Future<void> main(List<String> args, SendPort port) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    received = request;
    sent = await utf8.decodeStream(request);
    final response = request.response..statusCode = status;
    response.headers.removeAll('content-type');
    response.headers.set('content-type', contentType);
    answerHeaders.forEach(response.headers.set);
    response.add(utf8.encode(body));
    await response.close();
  });
  final api = ApiClient(baseUrl: 'http://127.0.0.1:${server.port}').default_;
  final out = <String, Object?>{};

  void answer(int code, String text, [String type = 'application/json']) {
    status = code;
    body = text;
    contentType = type;
  }

  Future<void> run(String key, Future<Object?> Function() call) async {
    try {
      out[key] = await call();
    } on ApiDecodingException catch (e) {
      out[key] = 'decoding ${e.cause.runtimeType}';
    } catch (error) {
      out[key] = 'unexpected $error';
    }
  }

  // `+`, `/` and `=` in every alphabet-sensitive place.
  final bytes = Uint8List.fromList([251, 255, 254, 62, 63]);
  Uint8List text(String value) => Uint8List.fromList(utf8.encode(value));

  // A model with a property in every position.
  final payload = Payload(
    data: bytes,
    url: bytes,
    encoded: text('a'),
    image: text('b'),
    typed: text('c'),
    maybe: null,
    preset: text('hello'),
    blob: text('d'),
    nullableBlob: text('e'),
    kind: Kind.aGk,
    list: [bytes, text('f')],
    nullableList: [null, text('g')],
    nested: [
      [bytes],
    ],
    map: {'k': bytes},
    nullableMap: {'k': null, 'l': text('h')},
    mapOfLists: {
      'k': [text('i')],
    },
    child: Uint8list(uint8list: text('j')),
    either: EitherBytes(bytes),
    choice: PayloadChoiceBytes(bytes),
    patterned: {'x-a': text('k')},
    quoted: 'a=3Db',
    text: 'plain',
  );
  final json = payload.toJson();
  out['toJson'] = jsonEncode(json);
  final back = Payload.fromJson(
    jsonDecode(jsonEncode(json)) as Map<String, dynamic>,
  );
  out['equal'] = back == payload;
  out['same hash'] = back.hashCode == payload.hashCode;
  out['preset'] = utf8.decode(back.preset!);
  out['other bytes are unequal'] = back != back.copyWith(data: text('z'));
  out['other nested bytes are unequal'] =
      back !=
      back.copyWith(
        nested: [
          [text('z')],
        ],
      );
  out['value variants'] =
      EitherBytes(text('q')) == EitherBytes(text('q')) &&
      EitherBytes(text('q')).hashCode == EitherBytes(text('q')).hashCode &&
      EitherBytes(text('q')) != EitherBytes(text('r'));
  // Both alphabets, no padding, line breaks.
  Uint8List decode(String value) =>
      Payload.fromJson({'data': value, 'url': value}).data;
  out['lenient'] = [
    for (final value in ['+//+Pj8=', '-__-Pj8', '+//+\r\nPj8', ' +//+Pj8= '])
      decode(value).join(','),
  ].join(';');
  out['empty'] = decode('').length;

  answer(200, jsonEncode(json));
  await run('payload', () async => await api.sendPayload(payload) == payload);
  out['payload sent'] = sent;
  for (final invalid in ['a', 'ab=c', 'no!']) {
    answer(200, jsonEncode({...json, 'data': invalid}));
    await run('invalid $invalid', () => api.sendPayload(payload));
  }
  answer(200, jsonEncode({...json, 'data': 7}));
  await run('not a string', () => api.sendPayload(payload));

  // Bare bodies.
  answer(200, '"-__-Pj8"');
  await run('bare', () async => (await api.sendBare(bytes)).join(','));
  out['bare sent'] = sent;
  answer(200, '"?"');
  await run('bare invalid', () => api.sendBare(bytes));
  answer(200, 'null');
  await run('bare null', () => api.sendBareNullable(body: null));
  out['bare null sent'] = sent;
  await run('bare nullable', () => api.sendBareNullable(body: bytes));
  out['bare nullable sent'] = sent;
  answer(200, '["aGk=",null]');
  await run(
    'bare list',
    () async =>
        (await api.sendBareList([bytes])).map((e) => e?.join(',')).join(';'),
  );
  out['bare list sent'] = sent;
  answer(200, '{"k":"aGk="}');
  await run(
    'bare map',
    () async => (await api.sendBareMap(
      SendBareMapRequest(additionalProperties: {'k': bytes}),
    ))['k']!.join(','),
  );
  out['bare map sent'] = sent;

  // Parameters.
  answerHeaders = {'x-digest': 'aGk', 'x-digests': 'aGk=, eW8='};
  answer(204, '');
  await run('params', () async {
    final response = await api.getParamsWithResponse(
      bytes,
      q: bytes,
      u: bytes,
      list: [bytes, text('hi')],
      xBlob: bytes,
      xList: [bytes, text('hi')],
      xText: bytes,
      session: bytes,
      filter: [bytes],
    );
    final headers = response.typedHeaders;
    return '${utf8.decode(headers.xDigest!)} '
        '${headers.xDigests!.map(utf8.decode).join(',')}';
  });
  out['path'] = received.uri.path;
  out['query'] = received.uri.query;
  out['q'] = received.uri.queryParameters['q'];
  out['x-blob'] = received.headers.value('x-blob');
  out['x-list'] = received.headers.value('x-list');
  out['x-text'] = received.headers.value('x-text');
  out['cookie'] = received.headers.value('cookie');
  answerHeaders = {'x-digest': '!'};
  // A typed header is parsed when it is read, like any other one.
  try {
    final response = await api.getParamsWithResponse(
      bytes,
      q: bytes,
      xBlob: bytes,
    );
    response.typedHeaders.xDigest;
  } on FormatException {
    out['invalid header'] = 'FormatException';
  }
  answerHeaders = const {};

  // The default of the model applies when the key is absent.
  out['default'] = utf8.decode(
    Payload.fromJson({'data': '', 'url': ''}).preset!,
  );

  // Forms.
  await run(
    'form',
    () =>
        api.sendForm(Form(data: bytes, url: bytes, list: [bytes, text('hi')])),
  );
  out['form sent'] = sent;
  await run(
    'form map',
    () => api.sendFormMap(FormMap(additionalProperties: {'k': bytes})),
  );
  out['form map sent'] = sent;
  await run(
    'multipart',
    () =>
        api.sendMultipart(Parts(data: bytes, list: [text('hi')], typed: bytes)),
  );
  out['multipart sent'] = sent;

  // Bytes under the values of a map-only form.
  await run(
    'multipart map',
    () => api.sendMultipartMap(
      SendMultipartMapRequest(
        additionalProperties: {
          'outer': {'inner': text('hi')},
        },
      ),
    ),
  );
  out['multipart map sent'] = sent;
  await run(
    'multipart objects',
    () => api.sendMultipartObjects(
      SendMultipartObjectsRequest(
        additionalProperties: {
          'outer': SendMultipartObjectsRequestValue(
            b: text('hi'),
            u: SendMultipartObjectsRequestValueUbytes(text('yo')),
          ),
        },
      ),
    ),
  );
  out['multipart objects sent'] = sent;

  // Bytes in a union that also takes a list, written as JSON text.
  final one = Uint8List.fromList([255]);
  await run('union params', () => api.getUnionParams(one: one, many: [one]));
  out['union one'] = received.uri.queryParameters['one'];
  out['union many'] = received.uri.queryParameters['many'];

  // Stream items.
  answer(200, '"aGk="\n"eW8"\n', 'application/jsonl');
  await run(
    'lines',
    () async => (await api.getLines().map(utf8.decode).toList()).join(','),
  );

  await server.close(force: true);
  port.send(out);
}

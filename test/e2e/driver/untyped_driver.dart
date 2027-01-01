// Driver of test/e2e/untyped_schemas_e2e_test.dart. Not analyzed in place: the
// test copies it next to the code generated from `untyped_schemas.yaml`, then
// runs it in its own isolate.
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'generated/generated.dart';

/// Records the bytes of each request as they go on the wire and answers with
/// a canned JSON body.
class _RecordingAdapter implements HttpClientAdapter {
  final bodies = <String, List<int>>{};
  final requests = <String, String>{};
  final contentTypes = <String, String?>{};

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final body = BytesBuilder();
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        body.add(chunk);
      }
    }
    final key = options.headers['x-case'] as String? ?? options.uri.path;
    bodies[key] = body.takeBytes();
    contentTypes[key] = options.contentType;
    requests[options.uri.path] = '${options.uri} ${options.headers['X-Trace']}';
    if (const {
          '/note',
          '/form-alias',
          '/multipart-alias',
          '/multipart-upload',
          '/tags',
        }.contains(options.uri.path) ||
        options.uri.path.startsWith('/lookup/')) {
      return ResponseBody.fromString('', 204);
    }
    final answer = switch (options.uri.path) {
      '/things' => [
        1,
        null,
        'a',
        {'k': 1},
      ],
      '/either' => null,
      _ => 3,
    };
    return ResponseBody.fromString(
      jsonEncode(answer),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final results = <String, Object?>{};

  for (final (key, value) in <(String, Object?)>[
    ('int', 3),
    ('string', 'on'),
    ('list', [1, 'a']),
    ('map', {'a': 1}),
  ]) {
    final setting = Setting.fromJson({'value': value});
    results['value $key'] = setting.value;
    results['roundtrip $key'] = setting.toJson()['value'];
  }

  final full = Setting.fromJson({
    'value': null,
    'meta': 7,
    'negated': true,
    'described': 'x',
    'ref': [1],
    'list': [1, 'a', null],
    'attributes': {'k': 1, 'j': 'v'},
  });
  results['null value'] = full.value;
  results['meta'] = full.meta;
  results['negated'] = full.negated;
  results['described'] = full.described;
  results['ref'] = full.ref;
  results['list'] = List<Object?>.of(full.list!);
  results['attributes'] = Map<String, Object?>.of(full.attributes!);

  final json = full.toJson();
  results['json meta'] = json['meta'];
  results['json list'] = List<Object?>.of(json['list'] as List);
  results['json attributes'] = json['attributes'];

  results['absent'] = Setting.fromJson({'value': null}).meta;
  results['absent json has meta'] = Setting.fromJson({
    'value': null,
  }).toJson().containsKey('meta');
  results['equal'] =
      Setting.fromJson({'value': 1}) == Setting.fromJson({'value': 1});
  results['copyWith'] =
      Setting.fromJson({'value': 1}).copyWith(value: 'x').value;

  // An untyped schema aliased through an allOf is passed through too.
  final aliased = Aliased.fromJson({
    'alias': {'a': 1},
    'aliases': [1, null, 'x'],
  });
  results['alias'] = aliased.alias;
  results['aliases'] = List<Object?>.of(aliased.aliases!);
  results['aliased json'] = jsonDecode(jsonEncode(aliased.toJson()));

  // A required untyped writeOnly property is sent even when null; an optional
  // one is omitted.
  final credentials = Credentials(secret: null);
  results['credentials json'] = credentials.toJson();
  results['credentials with values json'] =
      Credentials(secret: 's', hint: 'h').toJson();

  // The bytes an untyped JSON body puts on the wire.
  final adapter = _RecordingAdapter();
  final api =
      ApiClient(
        transport: DioTransport(
          Dio(BaseOptions(baseUrl: 'https://api.example.com'))
            ..httpClientAdapter = adapter,
        ),
      ).default_;
  await api.echoAnything('on', headers: {'x-case': 'string'});
  await api.echoAnything({'a': 1}, headers: {'x-case': 'map'});
  await api.echoAnything(
    Uint8List.fromList([1, 2, 3]),
    headers: {'x-case': 'bytes'},
  );
  await api.echoAnything([1, 'a'], headers: {'x-case': 'list'});
  await api.sendFlags(['on', null, 1], headers: {'x-case': 'flags'});
  await api.sendNote(body: 'on', headers: {'x-case': 'optional string'});
  await api.sendNote(headers: {'x-case': 'omitted'});
  results['wire'] = {
    for (final MapEntry(:key, :value) in adapter.bodies.entries)
      key: utf8.decode(value, allowMalformed: true),
  };
  results['wire bytes'] = adapter.bodies['bytes'];
  results['wire content type'] = adapter.contentTypes['list'];
  results['flags content type'] = adapter.contentTypes['flags'];
  results['things'] = await api.listThings();

  // A form body typed by an untyped schema is sent as it is.
  await api.sendFormAlias({'a': '1', 'b': 'x y'}, headers: {'x-case': 'form'});
  await api.sendMultipartAlias(
    ApiMultipartBody.fromMap({'k': 'v'}),
    headers: {'x-case': 'multipart'},
  );
  results['form body'] = utf8.decode(adapter.bodies['form']!);
  results['form content type'] = adapter.contentTypes['form'];
  results['multipart body'] = utf8.decode(adapter.bodies['multipart']!);

  // A multipart property typed by an untyped alias is a JSON part as it is.
  await api.sendUpload(Upload(meta: {'a': 1}), headers: {'x-case': 'upload'});
  results['upload body'] = utf8.decode(adapter.bodies['upload']!);

  // A response typed by a union with an untyped branch decodes a null body.
  final nullEither = await api.getEither();
  results['null either'] =
      nullEither is EitherAnything && nullEither.value == null;

  // Untyped query items are nullable.
  final List<Object?> tags = [1, 'a'];
  await api.findTags(tags: tags);

  // allOf of untyped members only is untyped; an object-defining sibling
  // keeps the schema an object.
  const TwoUntyped twoUntyped = 3;
  results['two untyped'] = twoUntyped;
  results['typed box'] = TypedBox.fromJson({}).toJson();
  results['closed box'] = ClosedBox.fromJson({}).toJson();
  results['open box'] = OpenBox.fromJson({}).toJson();
  results['empty box'] = EmptyBox.fromJson({}).toJson();

  // Parameters typed by an untyped alias are sent as they are.
  await api.lookup('k', filter: 'f', xTrace: 't');
  results['lookup'] = adapter.requests['/lookup/k'];

  // An allOf beside an untyped member keeps its own properties.
  results['box'] = Box.fromJson({'id': 4}).id;
  results['box json'] = Box(id: 4).toJson();

  // A union branch that is an untyped alias holds the value as it is.
  final either = Either.fromJson({'a': 1});
  results['either'] = either is EitherAnything ? either.value : 'wrong branch';
  results['either json'] = either.toJson();
  results['either string'] = Either.fromJson('s').toJson();

  // A property typed by such a union decodes a scalar too.
  final envelope = Envelope.fromJson({'choice': 3, 'maybe': 's'});
  results['envelope'] = envelope.choice is EitherAnything;
  results['envelope json'] = envelope.toJson();

  // A required property typed by such a union takes an explicit null, but the
  // key must be there.
  final nullChoice = Envelope.fromJson({'choice': null});
  results['null choice'] =
      nullChoice.choice is EitherAnything &&
      (nullChoice.choice as EitherAnything).value == null;
  results['null choice json'] = nullChoice.toJson();
  results['missing choice'] = _throws(() => Envelope.fromJson({}));

  // A required untyped property must be present (null is fine): a oneOf
  // dispatches on it.
  results['missing required'] = _throws(() => Setting.fromJson({}));
  results['explicit null required'] = _throws(
    () => Setting.fromJson({'value': null}),
  );
  final choice = Choice.fromJson({'name': 'Bob'});
  results['choice branch'] = choice.runtimeType.toString();
  results['choice a'] =
      Choice.fromJson({'metadata': null}).runtimeType.toString();
  results['choice a json'] = Choice.fromJson({'metadata': 1}).toJson();
  results['credentials omitted'] = _throws(() => Credentials.fromJson({}));

  port.send(results);
}

bool _throws(void Function() body) {
  try {
    body();
    return false;
  } catch (_) {
    return true;
  }
}

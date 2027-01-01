import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// Compiles the code generated from `response_names.yaml`: the model of a `201`
/// with a schema of its own must not take the name of an enum hoisted out of a
/// component, and only such a `201` takes a name.
void main() {
  late String source;
  late Object? message;

  setUpAll(() async {
    final generated = await generateFixture('response_names.yaml');
    source = generated.files.values.join('\n');
    message = await runGeneratedSource(generated.files, '''
import 'dart:isolate';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'generated/generated.dart';

class Adapter implements HttpClientAdapter {
  int status = 201;
  @override
  Future<ResponseBody> fetch(
    RequestOptions o,
    Stream<Uint8List>? s,
    Future<void>? c,
  ) async => ResponseBody.fromString(
    '{"url":"u","code":1,"reason":"missing"}',
    status,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );

  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final adapter = Adapter();
  final dio = Dio(BaseOptions(baseUrl: 'https://api.test'))
    ..httpClientAdapter = adapter;
  final api = ApiClient(transport: DioTransport(dio)).default_;
  final Object? taken = (await api.takenNameWithResponse()).data;
  final shape = GetShape.fromJson({'status201_response': 'a'});
  final created = GetShapeStatus201response.fromJson({'url': 'u'});
  adapter.status = 200;
  final ClashResponse3 clash = await api.clash();
  adapter.status = 201;
  final ClashResponse3 also = (await api.clashWithResponse()).data;
  adapter.status = 404;
  String? reason;
  try {
    await api.clash();
  } on Clash404Exception catch (e) {
    reason = e.body.reason;
  }
  port.send([
    '\${shape.status201Response?.toJson()} \${created.url}',
    '\${(taken as dynamic).toJson()}',
    '\${const TakenNameStatus201response(code: 2).toJson()}',
    [clash.url, also.url, reason, const ClashResponse(code: 3).code,
     const ClashStatus404response(code: 4).code],
  ]);
}
''');
  });

  test('a hoisted enum and the model of a 201 both exist', () {
    expect((message as List).first, 'a u');
  });

  test('the model of a 201 does not take the name of a component', () {
    expect((message as List).skip(1).take(2), ['{url: u}', '{code: 2}']);
  });

  test(
    'inline success and error bodies keep their own fields on a collision',
    () {
      expect((message as List).last, ['u', 'u', 'missing', 3, 4]);
    },
  );

  test('an array item keeps its name when only the array name is taken', () {
    expect(source, contains('class RowsResponseItem '));
  });

  test('a 201 that differs only in the order of map keys shares the model', () {
    expect(source, contains('class SameOrderResponse '));
    expect(source, isNot(contains('class SameOrderStatus201response ')));
  });

  test('the order of a list tells two schemas apart', () {
    expect(source, contains('class RequiredOrderStatus201response '));
  });

  test('a 201 without a model of its own reserves no name', () {
    for (final component in ['RefCreated', 'NullableCreated', 'PlainCreated']) {
      expect(source, contains('enum ${component}Status201response {'));
    }
  });
}

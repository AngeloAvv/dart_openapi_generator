import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

void main() {
  const fixture = 'local_response_refs/api.yaml';
  late Map<String, String> files;
  late List<Object?> result;

  setUpAll(() async {
    files = (await generateFixture(fixture)).files;
    result =
        (await runGeneratedSource(files, r"""
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'generated/generated.dart';

class Adapter implements HttpClientAdapter {
  int status = 200;
  String body = '';

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancel,
  ) async => ResponseBody.fromString(
    body,
    status,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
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
  final outcomes = <Object?>[];

  Future<void> decode(
    int status,
    String body,
    Future<ApiResponse<Object?>> Function() request, {
    bool tuple = false,
  }) async {
    adapter.status = status;
    adapter.body = body;
    final response = await request();
    final dynamic data = response.data;
    final json = data.toJson();
    outcomes.add([
      response.statusCode,
      data.runtimeType.toString(),
      // The tuple JSON may contain list views that cannot cross isolates.
      tuple ? jsonDecode(jsonEncode(json)) : json,
      if (tuple)
        (data.pets as List)
            .map((pet) => pet is Map ? 'Map' : pet.runtimeType.toString())
            .toList(),
    ]);
  }

  await decode(200, '{"item":{"url":"one"}}', api.getSeparateWithResponse);
  await decode(201, '{"item":{"code":201}}', api.getSeparateWithResponse);
  await decode(200, '{"item":{"url":"first"}}', api.getSharedWithResponse);
  await decode(201, '{"item":{"url":"second"}}', api.getSharedWithResponse);
  outcomes.add(GetSeparate.fromJson({'status201_response': 'a'}).status201Response?.toJson());
  await decode(200, '{"kind":"pet","meows":true}', api.getMappedWithResponse);
  await decode(201, '{"kind":"pet","barks":true}', api.getMappedWithResponse);
  await decode(200, '{"meows":true}', api.getDefaultedWithResponse);
  await decode(201, '{"kind":"other","barks":true}', api.getDefaultedWithResponse);
  await decode(200, '{"kind":"pet","meows":true}', api.getSharedDiscriminatorWithResponse);
  await decode(201, '{"barks":true}', api.getSharedDiscriminatorWithResponse);
  const tupleBody =
      '{"pets":[{"kind":"pet","meows":true},{"barks":true},{"kind":"kitten","meows":false}]}';
  await decode(200, tupleBody, api.getTupleWithResponse, tuple: true);
  await decode(201, tupleBody, api.getTupleWithResponse, tuple: true);
  await decode(202, tupleBody, api.getTupleWithResponse, tuple: true);
  port.send(outcomes);
}
"""))
            as List<Object?>;
  });

  test(
    'relative refs resolve to separate models and both responses decode',
    () {
      expect(result[0], [
        200,
        'GetSeparateResponse',
        {
          'item': {'url': 'one'},
        },
      ]);
      expect(result[1], [
        201,
        'GetSeparateStatus201response',
        {
          'item': {'code': 201},
        },
      ]);
      expect(result[4], 'a');
    },
  );

  test('reordered schemas with refs to the same target share one model', () {
    expect(result[2], [
      200,
      'GetSharedResponse',
      {
        'item': {'url': 'first'},
      },
    ]);
    expect(result[3], [
      201,
      'GetSharedResponse',
      {
        'item': {'url': 'second'},
      },
    ]);
    expect(
      files.values.join('\n'),
      isNot(contains('GetSharedStatus201response')),
    );
  });

  test('discriminator mappings resolve in the document of each response', () {
    expect(result[5], [
      200,
      'Cat',
      {'kind': 'pet', 'meows': true},
    ]);
    expect(result[6], [
      201,
      'Dog',
      {'kind': 'pet', 'barks': true},
    ]);
  });

  test('default mappings resolve in the document of each response', () {
    expect(result[7], [
      200,
      'Cat',
      {'meows': true},
    ]);
    expect(result[8], [
      201,
      'Dog',
      {'kind': 'other', 'barks': true},
    ]);
  });

  test('equivalent discriminator references share one response model', () {
    expect(result[9], [
      200,
      'Cat',
      {'kind': 'pet', 'meows': true},
    ]);
    expect(result[10], [
      201,
      'Dog',
      {'barks': true},
    ]);
    expect(
      files.values.any(
        (source) => source.contains('GetSharedDiscriminatorStatus201response'),
      ),
      isFalse,
    );
  });

  test('reordered tuple discriminators keep both responses typed', () {
    const json = {
      'pets': [
        {'kind': 'pet', 'meows': true},
        {'barks': true},
        {'kind': 'kitten', 'meows': false},
      ],
    };
    expect(result.sublist(11, 13), [
      [
        200,
        'GetTupleResponse',
        json,
        ['Cat', 'Dog', 'Cat'],
      ],
      [
        201,
        'GetTupleResponse',
        json,
        ['Cat', 'Dog', 'Cat'],
      ],
    ]);
  });

  test('different tuple discriminator targets keep the elements untyped', () {
    expect((result[13] as List).last, ['Map', 'Map', 'Map']);
  });

  test('generation is deterministic for the split responses', () async {
    expect((await generateFixture(fixture)).files, files);
  });
}

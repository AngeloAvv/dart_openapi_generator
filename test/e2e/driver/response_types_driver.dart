// Driver of test/e2e/response_types_e2e_test.dart. Copied next to the
// generated code and run in its own isolate: it answers each request with a
// canned JSON body and sends back what the generated client decoded.
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'generated.dart';

class _CannedAdapter implements HttpClientAdapter {
  String body = '';
  int status = 200;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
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
  final adapter = _CannedAdapter();
  final dio = Dio(BaseOptions(baseUrl: 'https://api.test'))
    ..httpClientAdapter = adapter;
  final api = ApiClient(transport: DioTransport(dio)).regression;
  final decoded = <String, String>{};

  // Enum values are reported by their wire value.
  Object? wire(Object? value) => switch (value) {
    final Enum e => (e as dynamic).toJson(),
    final List<Object?> list => [for (final item in list) wire(item)],
    final Map<Object?, Object?> map => {
      for (final MapEntry(:key, :value) in map.entries) key: wire(value),
    },
    _ => value,
  };
  Future<void> call(
    String name,
    String body,
    Future<Object?> Function() request,
  ) async {
    adapter.body = body;
    decoded[name] = '${wire(await request())}';
  }

  await call('listEnums', '["a","b"]', api.listEnums);
  await call('listColors', '["red"]', api.listColors);
  await call('readColor', '"green"', api.readColor);
  await call('readState', '"b"', api.readState);
  await call('readRatio', '1', api.readRatio);
  await call('nestedEnums', '[{"k":["a"]}]', api.nestedEnums);
  await call('colorMap', '{"k":"red"}', api.colorMap);
  await call('componentColors', '["green"]', api.componentColors);
  await call('componentRows', '[{"n":"x"}]', () async {
    return (await api.componentRows()).map((row) => row.n).toList();
  });
  await call('moreRows', '[{"n":"y"}]', () async {
    return (await api.moreRows()).map((row) => row.n).toList();
  });
  await call('readBlobs', '{"k":"xx"}', api.readBlobs);
  await call('readLoose', '{"a":1,"b":"c"}', () async {
    return (await api.readLoose()).map((k, v) => MapEntry(k, v.toJson()));
  });
  await call('listNames', '["n"]', api.listNames);

  await call('readWrapped', '"a"', api.readWrapped);
  await call('listWrapped', '["b"]', api.listWrapped);

  await call('readAlias', '"red"', api.readAlias);
  await call('listAlias', '["green"]', api.listAlias);
  Future<Object?> values() async {
    final Values result = await api.listValues();
    return result;
  }

  Future<Object?> aliases() async {
    final Aliases result = await api.listAliases();
    return result;
  }

  await call('listValues', '["a"]', values);
  await call('listAliases', '["red"]', aliases);
  await call('readCounts', '{"a":{"b":1.0}}', api.readCounts);
  await call('readAmounts', '{"a":9007199254740993}', api.readAmounts);

  decoded['wrappedRows'] =
      '${await () async {
        adapter.body = '[{"n":"x"}]';
        return (await api.listWrappedRows()).map((row) => row.n).toList();
      }()}';
  decoded['nestedWrappedRows'] =
      '${await () async {
        adapter.body = '[[{"n":"y"}]]';
        final rows = await api.listNestedWrappedRows();
        return rows.map((r) => r.map((row) => row.n).toList()).toList();
      }()}';

  await call('readRatios', '{"a":9007199254740993}', api.readRatios);
  await call('readOneRatio', '9007199254740993', api.readOneRatio);
  await call('listRatios', '[9007199254740993]', api.listRatios);
  await call('readOptionalTree', '[{"a":null}]', api.readOptionalTree);
  await call('readLoop', '[{"k":null}]', api.readLoop);
  await call('sendLoop', '"ok"', () => api.sendLoop(null));
  await call('readTree', '[{"a":[{"b":[]}]}]', api.readTree);
  await call('readTreeMap', '{"k":[{"a":[{}]}]}', api.readTreeMap);
  await call('readNullableTree', '[{"a":null}]', api.readNullableTree);
  await call('listNullableRows', 'null', api.listNullableRows);
  adapter.status = 202;
  adapter.body = '[{"name":"x"}]';
  decoded['listItems'] =
      '${[for (final item in await api.listItems()) item.name]}';
  adapter.status = 206;
  adapter.body = '{"id":1}';
  decoded['getJob'] = '${(await api.getJob()).id}';

  port.send(decoded);
}

import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

void main() {
  test('only emitted query keys conflict, including nested defaults', () async {
    final generated = await generateFixture('parameter_allof.yaml');
    expect(
      await runGeneratedSource(generated.files, r"""
import 'dart:isolate';
import 'package:dio/dio.dart';
import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final dio = Dio();
  final queries = <String>[];
  dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
    queries.add(options.uri.query);
    handler.resolve(Response(requestOptions: options, statusCode: 204));
  }));
  final api = ApiClient(dio: dio).items;
  Future<void> rejects(Future<void> call, String key) async {
    try {
      await call;
      throw StateError('Expected duplicate $key');
    } on ArgumentError catch (error) {
      if (!error.toString().contains(key)) rethrow;
    }
  }
  await api.check(page: 7);
  await api.check(page: 7, filter: CheckFilterParameter(id: 'a'), ids: [1, 2]);
  await rejects(api.check(page: 7, filter: CheckFilterParameter(page: 2)), 'page');
  await rejects(api.check(page: 7, detail: Paging(page: 1), detailPage: 2), 'detail[page]');
  final reserved = ReservedFilterParameter(detailPage: 3);
  dio.options.queryParameters = {'detail': {'page': 9}};
  await rejects(api.reserved(filter: reserved), 'detail[page]');
  dio.options.queryParameters = {'detail[page]': 9};
  await api.reserved(filter: reserved);
  port.send(queries);
}
"""),
      ['page=7', 'page=7&id=a&ids=1&ids=2', 'detail%5Bpage%5D=3'],
    );
  });

  test(
    'nested Dio keys and reserved scalar keys coexist in either order',
    () async {
      final generated = await generateFixture('parameter_allof.yaml');
      expect(
        await runGeneratedSource(generated.files, r"""
import 'dart:isolate';
import 'package:dio/dio.dart';
import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final dio = Dio();
  final queries = <Map<String, List<String>>>[];
  dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
    queries.add({for (final e in options.uri.queryParametersAll.entries) e.key: e.value.toList()});
    handler.resolve(Response(requestOptions: options, statusCode: 204));
  }));
  final api = ApiClient(dio: dio).items;
  final filter = Nested(paging: Paging(page: 1));
  await api.nested(filter: filter, paging: 7);
  await api.reversed(filter: filter, paging: 7);
  try {
    await api.nested(filter: filter, paging: 7, pagingPage: 2);
    throw StateError('Expected a duplicate paging[page] error');
  } on ArgumentError catch (error) {
    if (!error.toString().contains('paging[page]')) rethrow;
  }
  try {
    await api.reversed(filter: filter, paging: 7, pagingPage: 2);
    throw StateError('Expected overlapping ordinary keys');
  } on ArgumentError catch (error) {
    if (!error.toString().contains('paging[page]')) rethrow;
  }
  port.send(queries);
}
"""),
        List.filled(2, {
          'paging': ['7'],
          'paging[page]': ['1'],
        }),
      );
    },
  );

  test('a composed parameter sends referenced and sibling fields', () async {
    final generated = await generateFixture('parameter_allof.yaml');
    expect(
      await runGeneratedSource(generated.files, r"""
import 'dart:isolate';
import 'package:dio/dio.dart';
import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
    port.send({...options.uri.queryParameters});
    handler.resolve(Response(requestOptions: options, statusCode: 204));
  }));
  await ApiClient(dio: dio).items.search(
    term: 'abc',
    ids: [7],
    filter: SearchFilterParameter(id: 'a', page: 2, limit: 3, mode: SearchFilterParameterMode.fast),
    detail: Item(id: 'c'),
    original: Item(id: 'b'),
  );
}
"""),
      {
        'id': 'a',
        'page': '2',
        'limit': '3',
        'detail[id]': 'c',
        'mode': 'fast',
        'original': 'id,b',
        'term': 'abc',
        'ids': '7',
      },
    );
  });
}

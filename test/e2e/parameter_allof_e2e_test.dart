import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

void main() {
  test('legacy and merged spreads reconcile in either order', () async {
    final generated = await generateFixture('parameter_allof.yaml');
    final result = await runGeneratedSource(generated.files, r"""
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
  final filter = MergedFilterParameter(page: 3);
  final errors = <String>[];
  for (final request in [
    () => api.merged(before: Extra(page: 2), filter: filter),
    () => api.merged(after: Extra(page: 2), filter: filter),
    () => api.merged(raw: Extra(page: 2), filter: filter),
    () => api.merged(before: Extra(page: 3), filter: filter, after: Extra()),
    () => api.merged(after: Extra(page: 3), filter: filter, before: Extra()),
    () => api.merged(nested: Extra(page: 2), separate: Extra(page: 4), filter: filter),
    () => api.merged(other: MergedOtherParameter.fromJson({'meta': {'b': 2, 'a': 1}}),
        filter: MergedFilterParameter.fromJson({'meta': {'a': 1, 'b': 2}})),
    () => api.merged(legacy: {'meta': {'b': 9, 'a': 1}},
        filter: MergedFilterParameter.fromJson({'meta': {'a': 1, 'b': 2}})),
  ]) {
    try {
      await request();
    } on ArgumentError catch (error) {
      errors.add(error.toString());
    }
  }
  port.send([queries, errors]);
}
""");
    expect(result, [
      [
        {
          'page': ['3'],
        },
        {
          'page': ['3'],
        },
        {
          'page': ['3'],
          'nested[page]': ['2'],
          'separate': ['page,4'],
        },
        {
          'meta[a]': ['1'],
          'meta[b]': ['2'],
        },
      ],
      [contains('page'), contains('page'), contains('page'), contains('meta')],
    ]);
  });

  test(
    'merged query fields agree with standalone arguments or fail before dispatch',
    () async {
      final generated = await generateFixture('parameter_allof.yaml');
      final result = await runGeneratedSource(generated.files, r"""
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
  final filter = MergedFilterParameter.fromJson({'page': 3, 'id': 'a', 'x-tag': 'blue'});
  final requiredFilter = CombinedFilterParameter(page: 3);
  final reserved = ReservedFilterParameter.fromJson({'page': 3, 'x-tag': 'red'});
  final errors = <String>[];
  for (final request in [
    () => api.merged(filter: filter),
    () => api.merged(filter: filter, page: 3, id: 'a'),
    () => api.combined(filter: requiredFilter, page: 3),
    () => api.reserved(filter: reserved, page: 3),
    () => api.merged(filter: filter, page: 4),
    () => api.merged(filter: filter, id: 'b'),
    () => api.combined(filter: requiredFilter, page: 4),
    () => api.reserved(filter: reserved, page: 4),
  ]) {
    try {
      await request();
    } on ArgumentError catch (error) {
      errors.add(error.toString());
    }
  }
  port.send([queries, errors]);
}
""");
      final merged = {
        'page': ['3'],
        'id': ['a'],
        'x-tag': ['blue'],
      };
      expect(result, [
        [
          merged,
          merged,
          {
            'page': ['3'],
          },
          {
            'page': ['3'],
            'x-tag': ['red'],
          },
        ],
        [contains('page'), contains('id'), contains('page'), contains('page')],
      ]);
    },
  );

  test(
    'an open merged filter preserves extras and cannot replace page',
    () async {
      final generated = await generateFixture('parameter_allof.yaml');
      expect(
        await runGeneratedSource(generated.files, r"""
import 'dart:isolate';
import 'package:dio/dio.dart';
import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final dio = Dio();
  final queries = <Map<String, String>>[];
  dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
    queries.add({...options.uri.queryParameters});
    handler.resolve(Response(requestOptions: options, statusCode: 204));
  }));
  final api = ApiClient(dio: dio).items;
  await api.browse(page: 7);
  await api.browse(page: 7, filter: BrowseFilterParameter.fromJson({
    'id': 'a', 'page': null, 'x-tag': 'blue',
  }));
  Future<String> conflict(Future<void> call) async {
    try {
      await call;
      throw StateError('Expected a conflicting page argument');
    } on ArgumentError catch (error) {
      return error.toString();
    }
  }
  final inline = await conflict(api.browse(page: 7, filter: BrowseFilterParameter(page: 2)));
  final referenced = await conflict(api.browse(page: 7, byRef: BrowseByRefParameter(page: 2)));
  port.send([queries, inline, referenced]);
}
"""),
        [
          [
            {'page': '7'},
            {'page': '7', 'id': 'a', 'x-tag': 'blue'},
          ],
          contains('page'),
          contains('page'),
        ],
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
    filter: SearchFilterParameter(
      id: 'a',
      page: 2,
      limit: 3,
      mode: SearchFilterParameterMode.fast,
      sort: SearchFilterParameterSort.asc,
    ),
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
        'sort': 'asc',
        'original': 'id,b',
        'term': 'abc',
        'ids': '7',
      },
    );
  });
}

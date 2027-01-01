import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// The query of each of [calls] on the client generated from the fixture, as
/// the values received for every key.
Future<Object?> _queriesOf(List<String> calls) async {
  final generated = await generateFixture('parameter_allof.yaml');
  return runGeneratedSource(generated.files, """
import 'dart:isolate';
import 'package:dio/dio.dart';
import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final dio = Dio();
  final queries = <Map<String, List<String>>>[];
  dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
    queries.add({
      for (final e in options.uri.queryParametersAll.entries) e.key: [...e.value],
    });
    handler.resolve(Response(requestOptions: options, statusCode: 204));
  }));
  final api = ApiClient(transport: DioTransport(dio)).items;
  ${calls.map((call) => 'await api.$call;').join('\n  ')}
  port.send(queries);
}
""");
}

void main() {
  test('a composed parameter sends referenced and sibling fields', () async {
    final queries = await _queriesOf([
      """search(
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
      )""",
    ]);
    expect(queries, [
      {
        'id': ['a'],
        'page': ['2'],
        'limit': ['3'],
        'mode': ['fast'],
        'sort': ['asc'],
        'detail[id]': ['c'],
        'original': ['id,b'],
        'term': ['abc'],
        'ids': ['7'],
      },
    ]);
  });

  test('an open composed parameter keeps undeclared keys', () async {
    final queries = await _queriesOf([
      "merged(filter: MergedFilterParameter.fromJson({'id': 'a', 'page': null, 'x-tag': 'blue'}))",
      "reserved(page: 1, filter: ReservedFilterParameter.fromJson({'x-tag': 'red'}))",
    ]);
    expect(queries, [
      {
        'id': ['a'],
        'x-tag': ['blue'],
      },
      {
        'page': ['1'],
        'x-tag': ['red'],
      },
    ]);
  });

  test('a composed field never replaces or repeats another argument', () async {
    const filter = 'filter: MergedFilterParameter(page: 3)';
    const reserved = 'filter: ReservedFilterParameter(page: 3)';
    const page2 = {
      'page': ['2'],
    };
    final cases = {
      'merged(page: 2, $filter)': page2,
      'merged(before: Extra(page: 2), $filter)': page2,
      'merged(after: Extra(page: 2), $filter)': page2,
      'merged(raw: Extra(page: 2), $filter)': page2,
      'merged(after: Extra(), $filter)': {
        'page': ['3'],
      },
      'combined(page: 2, filter: CombinedFilterParameter(page: 3))': page2,
      'reserved(page: 2, $reserved)': page2,
      // A required array keeps its values and its format.
      "list(tags: ['a', 'b'], filter: ListFilterParameter(tags: 'c'))": {
        'tags': ['a|b'],
      },
      // The map keeps its bracketed form, which allowReserved does not have.
      """reserved(
        page: 2,
        legacy: {'meta': {'a': 1}},
        filter: ReservedFilterParameter.fromJson({'meta': {'a': 1}}),
      )""": {
        'page': ['2'],
        'meta[a]': ['1'],
      },
      // A reserved deep object writes its brackets unencoded.
      """reserved(
        page: 2,
        deep: Extra(page: 4),
        filter: ReservedFilterParameter.fromJson({'deep[page]': 5}),
      )""": {
        'page': ['2'],
        'deep[page]': ['4'],
      },
      // Different wire keys do not conflict.
      'merged(nested: Extra(page: 2), separate: Extra(page: 4), $filter)': {
        'page': ['3'],
        'nested[page]': ['2'],
        'separate': ['page,4'],
      },
    };
    expect(await _queriesOf([...cases.keys]), [...cases.values]);
  });

  test(
    'other arguments are unaffected when the composed one is omitted',
    () async {
      expect(
        await _queriesOf([
          'merged(before: Extra(page: 1), after: Extra(page: 2))',
        ]),
        [
          {
            'page': ['2'],
          },
        ],
      );
    },
  );
}

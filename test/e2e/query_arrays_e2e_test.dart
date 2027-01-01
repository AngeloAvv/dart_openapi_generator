import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

void main() {
  test('form arrays omit null items while JSON preserves them', () async {
    final generated = await generateFixture('query_arrays.yaml');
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
  const items = ['a', null, 'b'];
  await ApiClient(transport: DioTransport(dio)).items.listItems(
    ids: ['a', null], csv: items, spaces: items, pipes: items, json: items,
  );
}
"""),
      {
        'ids': 'a',
        'csv': 'a,b',
        'spaces': 'a b',
        'pipes': 'a|b',
        'json': '["a",null,"b"]',
      },
    );
  });

  test('a form querystring array is a pre-encoded string', () async {
    final generated = await generateFixture('querystring_array.yaml');
    final source = generated.files.values.join();
    expect(source, contains('String? q'));
    expect(source, contains('Object? pairs'));
    expect(source, contains('Terms? terms'));
    expect(source, contains('Criteria? criteria'));
    expect(
      generated.warnings,
      containsAll([
        allOf(contains('"q"'), contains('sent as a String')),
        for (final name in ['pairs', 'filter', 'terms', 'criteria'])
          allOf(contains('"$name"'), contains('throws an ArgumentError')),
      ]),
    );
  });

  test('a form querystring union rejects only its lists', () async {
    final generated = await generateFixture('querystring_array.yaml');
    expect(
      await runGeneratedSource(generated.files, r"""
import 'dart:isolate';
import 'package:dio/dio.dart';
import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final dio = Dio();
  final sent = <String>[];
  dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
    sent.add(options.uri.query);
    handler.resolve(Response(requestOptions: options, statusCode: 204));
  }));
  final search = ApiClient(transport: DioTransport(dio)).search;
  const encoded = 'a=1&b=%20x';
  const map = {'a': 'x y', 'b': [1, 2]};
  await search.search(q: encoded);
  await search.unionSearch(pairs: encoded);
  await search.namedSearch(terms: Terms.fromJson(encoded));
  await search.mixedSearch(filter: map);
  await search.namedMixedSearch(criteria: Criteria.fromJson(map));
  for (final call in [
    () => search.unionSearch(pairs: ['a']),
    () => search.namedSearch(terms: Terms.fromJson(['a'])),
    () => search.mixedSearch(filter: ['a']),
    () => search.namedMixedSearch(criteria: Criteria.fromJson(['a'])),
  ]) {
    try {
      await call();
    } on ArgumentError catch (e) {
      sent.add('rejected ${e.name}');
    }
  }
  port.send(sent);
}
"""),
      [
        'a=1&b=%20x',
        'a=1&b=%20x',
        'a=1&b=%20x',
        'a=x+y&b=1&b=2',
        'a=x+y&b=1&b=2',
        'rejected pairs',
        'rejected terms',
        'rejected filter',
        'rejected criteria',
      ],
    );
  });
}

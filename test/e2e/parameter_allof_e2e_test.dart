import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

void main() {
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

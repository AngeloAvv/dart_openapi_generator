import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

void main() {
  test('a composed parameter sends fields from both references', () async {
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
    filter: SearchFilterParameter(id: 'a', page: 2),
  );
}
"""),
      {'id': 'a', 'page': '2', 'term': 'abc', 'ids': '7'},
    );
  });
}

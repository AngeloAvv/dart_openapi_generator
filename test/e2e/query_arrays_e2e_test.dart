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
  await ApiClient(dio: dio).items.listItems(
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

  test(
    'a form querystring array falls back to a raw string with a warning',
    () async {
      final generated = await generateFixture('querystring_array.yaml');
      expect(
        generated.warnings,
        contains(allOf(contains('search'), contains('"q"'))),
      );
      expect(generated.files.values.join(), contains('String? q'));
      expect(generated.files.values.join(), contains('String? pairs'));
    },
  );
}

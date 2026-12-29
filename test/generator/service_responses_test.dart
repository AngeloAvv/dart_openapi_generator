import 'package:test/test.dart';

import '../support/fixtures.dart';

void main() {
  late Map<String, String> files;
  late List<String> warnings;
  late String items;
  late String api;

  setUpAll(() async {
    final generated = await generateFixture('responses.yaml');
    files = generated.files;
    warnings = generated.warnings;
    items = files['services/items_api.dart']!;
    api = files['services/default_api.dart']!;
  });

  test('the runtime files are exported and keep Dio out', () {
    for (final name in ['api_response.dart', 'api_exception.dart']) {
      expect(files['generated.dart'], contains("export '$name';"));
      expect(files[name], isNot(contains('package:dio')));
      expect(files[name], isNot(contains('Dio')));
    }
  });

  test('a schema named like a runtime class is renamed, with a warning', () {
    expect(files['models/api_response2.dart'], contains('class ApiResponse2 '));
    expect(warnings, contains(contains('generated as "ApiResponse2"')));
  });

  test('a twin never takes the name of an operation', () {
    expect(items, contains(' getItemWithResponse2('));
    expect(items, contains(' getItemWithResponseWithResponse('));
  });

  test('an exception class never takes the name of a model', () {
    // The fixture has a `get_item404_exception` schema.
    expect(
      files['models/get_item404_exception.dart'],
      contains('class GetItem404Exception '),
    );
    expect(
      items,
      contains('class GetItem404Exception2 extends ApiResponseException'),
    );
  });

  test('the request is written once, for both methods', () {
    expect('_dio.get<dynamic>'.allMatches(items), hasLength(2));
    expect(methodSource(items, 'getItem'), contains('_getItemRequest('));
    expect(items, isNot(contains('// NOTE:')));
  });

  test('the dartdoc lists what a method throws', () {
    final doc = methodSource(
      items,
      'getItem',
    ).replaceAll(RegExp(r'\n\s*/// '), ' ');
    expect(doc, contains('Throws [GetItem404Exception2]'));
    expect(doc, contains('on 404: No such item.'));
    expect(doc, contains('Throws [GetItem4XXException] on 4XX:'));
    expect(doc, contains('[GetItemDefaultException] on any other error'));
    expect(doc, contains('[ApiTransportException] when no response arrives.'));
  });

  test('default is no exception when it is the successful response', () {
    expect(api, isNot(contains('GetDefaultDefaultException')));
    expect(api, contains('class GetDefaultResponseHeaders'));
  });

  test('the request asks for what reads every 2xx response', () {
    expect(
      methodSource(api, 'getMixed'),
      contains('responseType: dio_.ResponseType.bytes'),
    );
    expect(
      methodSource(api, 'getTextMix'),
      contains('responseType: dio_.ResponseType.plain'),
    );
  });

  test('a client named like a runtime class fails the build', () {
    expect(
      generateFixture('responses.yaml', clientName: 'ApiException'),
      throwsArgumentError,
    );
  });
}

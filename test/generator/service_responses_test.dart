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
    for (final name in [
      'api_response.dart',
      'api_exception.dart',
      'api_server_sent_event.dart',
      'api_transport.dart',
    ]) {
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

  test('the request is written once, for both methods', () {
    expect(
      "path: '/items/\${Uri.encodeComponent(id)}'".allMatches(items),
      hasLength(2),
    );
    expect(methodSource(items, 'getItem'), contains('_getItemRequest('));
  });

  test('default is no error when it is the successful response', () {
    expect(api, contains('class GetDefaultResponseHeaders'));
  });

  test('both methods list what they throw', () {
    for (final method in ['createItem', 'createItemWithResponse']) {
      expect(
        methodSource(items, method),
        contains('Throws [CreateItem400Exception] on 400:'),
      );
    }
  });

  test('the request asks for what reads every 2xx response', () {
    expect(
      methodSource(api, 'getMixedWithResponse'),
      contains('responseType: ApiResponseType.bytes'),
    );
    // The plain method asks for its own body.
    expect(
      methodSource(api, 'getMixed'),
      contains('responseType: ApiResponseType.json'),
    );
    expect(
      requestSource(api, 'getTextMix'),
      contains('responseType: ApiResponseType.text'),
    );
  });

  test('a client named like a runtime class fails the build', () {
    expect(
      generateFixture('responses.yaml', clientName: 'ApiResponse'),
      throwsArgumentError,
    );
  });

  test('a headers class yields to a server variable enum', () async {
    final named = (await generateFixture('response_header_names.yaml')).files;
    expect(
      named['api_client.dart'],
      contains('enum ApiClientServer0ResponseHeaders {'),
    );
    final service = named['services/default_api.dart']!;
    expect(service, contains('class ApiClientServer0ResponseHeaders2 {'));
    // The line break of the operationId stays in the comment.
    expect(service, contains('responses of `read broken lines`.'));
  });
}

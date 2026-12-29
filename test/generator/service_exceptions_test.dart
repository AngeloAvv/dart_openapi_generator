import 'package:test/test.dart';

import '../support/fixtures.dart';

void main() {
  late Map<String, String> files;
  late List<String> warnings;
  late String items;
  late String api;

  setUpAll(() async {
    final generated = await generateFixture('exceptions.yaml');
    files = generated.files;
    warnings = generated.warnings;
    items = files['services/items_api.dart']!;
    api = files['services/default_api.dart']!;
  });

  test('the runtime file is exported and keeps Dio out', () {
    expect(files['generated.dart'], contains("export 'api_exception.dart';"));
    expect(files['api_exception.dart'], isNot(contains('package:dio')));
    expect(files['api_exception.dart'], isNot(contains('Dio')));
  });

  test('a schema named like a runtime class is renamed, with a warning', () {
    expect(
      files['models/api_exception2.dart'],
      contains('class ApiException2 '),
    );
    expect(warnings, contains(contains('generated as "ApiException2"')));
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
    expect(items, isNot(contains('// NOTE:')));
  });

  test('default is no exception when it is the successful response', () {
    expect(api, isNot(contains('GetDefaultDefaultException')));
  });

  test('a client named like a runtime class fails the build', () {
    expect(
      generateFixture('exceptions.yaml', clientName: 'ApiException'),
      throwsArgumentError,
    );
  });

  group('names', () {
    late Map<String, String> named;

    setUpAll(() async {
      named = (await generateFixture('exception_names.yaml')).files;
    });

    test('an exception class yields to a server variable enum', () {
      expect(
        named['api_client.dart'],
        contains('enum ApiClientServer0DefaultException {'),
      );
      expect(
        named['services/default_api.dart'],
        contains('class ApiClientServer0DefaultException2 extends'),
      );
    });

    test('a line break in an operationId stays in the comment', () {
      final source = named['services/default_api.dart']!;
      expect(source, contains('response of `read broken lines`.'));
      expect(source, contains('error `read broken lines` declares'));
    });
  });
}

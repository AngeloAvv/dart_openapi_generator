import 'package:test/test.dart';

import '../support/fixtures.dart';

void main() {
  late String service;

  setUpAll(() async {
    final generated = await generateFixture('issue_36.json');
    service = generated.files['services/regression_api.dart']!;
  });

  test('generates the schema and service for issue #36', () {
    expect(service, contains('Future<List<ListItemsStatus202responseItem>>'));
    expect(service, contains('GetJobStatus2xxresponse.fromJson'));
    expect(service, contains('Future<Map<String, int>>'));
  });

  test('a component array gives every operation the same type', () {
    expect(service, contains('Future<List<String>> componentColors('));
    expect(
      service,
      contains('Future<List<Map<String, dynamic>>> componentRows('),
    );
    expect(service, contains('Future<List<Map<String, dynamic>>> moreRows('));
  });

  test('does not import the model of a map response it does not use', () {
    expect(service, isNot(contains('color_map_response.dart')));
  });
}

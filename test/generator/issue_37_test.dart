import 'package:test/test.dart';

import '../support/fixtures.dart';

void main() {
  late String service;
  late List<String> warnings;

  setUpAll(() async {
    final generated = await generateFixture('issue_37.json');
    service = generated.files['services/regression_api.dart']!;
    warnings = generated.warnings;
  });

  test('an inline default response is the success response', () {
    final method = methodSource(service, 'getStatus');
    expect(method, contains('Future<GetStatusDefaultResponse>'));
    expect(method, contains('GetStatusDefaultResponse.fromJson'));
    expect(service, contains('get_status_default_response.dart'));
  });

  test('a default array of a component schema is typed and imported', () {
    expect(service, contains('Future<List<Problem>> listStatuses('));
    expect(service, contains("import '../models/problem.dart';"));
  });

  test('default describes the error body when a 2xx response exists', () {
    expect(service, contains('Future<GetJobResponse> getJob('));
    expect(service, contains('Future<Range> getRange('));
  });

  test('a HEAD default response has no body to decode', () {
    expect(service, contains('Future<void> exists('));
    expect(warnings.where((w) => w.contains('exists')), isEmpty);
  });

  test('a default response without content returns void, unwarned', () {
    expect(service, contains('Future<void> ping('));
    expect(warnings.where((w) => w.contains('ping')), isEmpty);
  });
}

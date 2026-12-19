import 'package:test/test.dart';

import '../support/fixtures.dart';

void main() {
  test('generates the schema and service for issue #36', () async {
    final generated = await generateFixture('issue_36.json');
    final sources = generated.files.values.join('\n');
    expect(sources, contains("Future<List<ListItemsStatus202responseItem>>"));
    expect(sources, contains("GetJobStatus2xxresponse.fromJson"));
    expect(sources, contains("Future<Map<String, int>>"));
  });
}

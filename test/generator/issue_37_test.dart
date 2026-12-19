import 'package:test/test.dart';

import '../support/fixtures.dart';

void main() {
  test('generates the schema and service for issue #37', () async {
    final generated = await generateFixture('issue_37.json');
    final sources = generated.files.values.join('\n');
    expect(sources, contains("Future<GetStatusDefaultResponse>"));
    expect(sources, contains("GetStatusDefaultResponse.fromJson"));
  });
}

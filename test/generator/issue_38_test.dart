import 'package:test/test.dart';

import '../support/fixtures.dart';

void main() {
  test('generates the schema and service for issue #38', () async {
    final generated = await generateFixture('issue_38.json');
    final sources = generated.files.values.join('\n');
    expect(sources, contains("final User? owner"));
    expect(sources, contains("Owner at this use site."));
    expect(sources, contains("json.containsKey('backup')"));
  });
}

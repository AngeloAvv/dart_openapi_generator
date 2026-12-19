import 'package:test/test.dart';

import '../support/fixtures.dart';

void main() {
  test('generates the schema and service for issue #40', () async {
    final generated = await generateFixture('issue_40.json');
    final sources = generated.files.values.join('\n');
    expect(sources, contains("final String? kind"));
    expect(sources, contains("final ExampleChoice? choice"));
    expect(sources, contains("const `example`"));
  });
}

import 'package:test/test.dart';

import '../support/fixtures.dart';

void main() {
  test('generates the schema and service for issue #42', () async {
    final generated = await generateFixture('issue_42.json');
    final sources = generated.files.values.join('\n');
    expect(sources, contains("final List<Object?>? items"));
    expect(sources, contains("final List<Object?>? tuple"));
    expect(sources, contains("tuple positions string, integer"));
  });
}

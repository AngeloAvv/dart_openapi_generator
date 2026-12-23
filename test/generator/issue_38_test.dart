import 'package:test/test.dart';

import '../support/fixtures.dart';

void main() {
  late Map<String, String> files;

  setUpAll(() async {
    files = (await generateFixture('issue_38.json')).files;
  });

  test('keywords next to a \$ref apply to that use', () {
    final holder = files['models/holder.dart']!;
    expect(holder, contains('final User? owner'));
    expect(holder, contains('/// Owner at this use site.'));
    expect(holder, contains("json.containsKey('backup')"));
    expect(holder, contains('List<User?>? members'));
    expect(files['models/user.dart'], contains('/// A user component.'));
  });

  test('summary documents a property only next to a \$ref', () {
    expect(
      files['models/holder.dart'],
      isNot(contains('Not a Schema Object keyword.')),
    );
  });

  test('a property named deprecated does not shadow the annotation', () {
    final holder = files['models/holder.dart']!;
    expect(holder, contains("@Deprecated('"));
    expect(holder, isNot(contains('@deprecated')));
  });

  test('a parameter is not documented by the referenced component', () {
    final service = files['services/default_api.dart']!;
    expect(service, contains('Match this user.'));
    expect(service, isNot(contains('A user component.')));
  });

  test('a content schema documents its parameter next to a \$ref', () async {
    final service =
        (await generateFixture(
          'issue_38_timestamp.json',
        )).files['services/default_api.dart']!;
    expect(service, contains('Match this event.'));
  });

  test('a nullable parameter is required but takes null', () async {
    final service =
        (await generateFixture(
          'issue_38_parameters.json',
        )).files['services/default_api.dart']!;
    expect(service, contains('required Color? color,'));
    expect(service, contains('required String? xText,'));
    expect(service, contains('required Color plain,'));
    // A path segment cannot be null.
    expect(service, contains('String id, {'));
  });
}

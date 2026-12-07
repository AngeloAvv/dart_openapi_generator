import 'package:test/test.dart';

import '../support/fixtures.dart';

void main() {
  late ({Map<String, String> files, List<String> warnings}) generated;

  setUpAll(() async {
    generated = await generateFixture('allof_inheritance.yaml');
  });

  String source(String name) =>
      generated.files.entries
          .firstWhere(
            (e) => e.key.endsWith('/$name.dart') || e.key == '$name.dart',
          )
          .value;

  group('multi-level allOf', () {
    test('merges the properties of every ancestor', () {
      final dog = source('dog');
      expect(dog, contains('bark'));
      expect(dog, contains('name'));
      expect(dog, contains('id'));
    });

    test('merges the required lists of every ancestor', () {
      final dog = source('dog');
      expect(dog, contains('required this.id'));
      expect(dog, contains('required this.name'));
      expect(dog, isNot(contains('required this.bark')));
    });
  });

  group('allOf member that cannot be merged', () {
    test('a oneOf member is reported, not dropped silently', () {
      expect(
        generated.warnings,
        contains(allOf(contains('Mixed'), contains('oneOf'))),
      );
    });

    test('the object members of that allOf are still merged', () {
      expect(source('mixed'), contains('id'));
    });
  });

  test('additionalProperties of a member is preserved', () {
    expect(source('collar'), contains('additionalProperties'));
  });
}

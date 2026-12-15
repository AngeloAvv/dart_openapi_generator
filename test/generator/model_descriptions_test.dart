import 'package:test/test.dart';

import '../support/fixtures.dart';

/// The `///` lines directly above the first line of [source] matching
/// [declaration], without the prefix.
List<String> _docAbove(String source, Pattern declaration) {
  final lines = source.split('\n');
  final at = lines.indexWhere((l) => l.contains(declaration));
  if (at < 0) throw StateError('Declaration $declaration not found');
  final doc = <String>[];
  for (var i = at - 1; i >= 0 && lines[i].trim().startsWith('///'); i--) {
    doc.insert(0, lines[i].trim().replaceFirst(RegExp(r'^/// ?'), ''));
  }
  return doc;
}

void main() {
  late Map<String, String> files;

  setUpAll(() async {
    files = (await generateFixture('descriptions.yaml')).files;
  });

  String model(String name) => files['models/$name.dart']!;

  group('class and enum docs', () {
    test('a class is documented with its description', () {
      expect(_docAbove(model('user'), 'final class User'), [
        'A registered user.',
      ]);
    });

    test('an enum is documented with its description', () {
      expect(_docAbove(model('role'), 'enum Role'), ["The user's role."]);
    });

    test('the title documents a schema with no description', () {
      expect(_docAbove(model('titled'), 'final class Titled'), [
        'A titled object',
      ]);
    });

    test('the description wins over the title', () {
      expect(_docAbove(model('both'), 'final class Both'), [
        'The description wins.',
      ]);
    });

    test('a typedef over a primitive or an array is documented', () {
      expect(_docAbove(model('handle'), 'typedef Handle'), [
        'A short user handle.',
      ]);
      expect(_docAbove(model('tags'), 'typedef Tags'), ['Free-form tags.']);
    });

    test('a schema with no description has no doc comment', () {
      expect(_docAbove(model('pet'), 'final class Dog'), isEmpty);
    });
  });

  group('field docs', () {
    test('a property description documents its field', () {
      expect(_docAbove(model('user'), 'final String? email;'), [
        'Primary email address.',
      ]);
    });

    test('an inline enum property documents its field', () {
      expect(_docAbove(model('user'), RegExp(r'final \w+\? status;')), [
        'Account status.',
      ]);
    });

    test('a property without description has no doc comment', () {
      expect(_docAbove(model('user'), 'final String id;'), isEmpty);
    });

    test('a \$ref property is not documented by the referenced schema', () {
      expect(_docAbove(model('user'), 'final Role? role;'), isEmpty);
    });
  });

  group('unions', () {
    test('a discriminated union is documented with its description', () {
      expect(_docAbove(model('pet'), 'sealed class Pet'), ['Any kind of pet.']);
    });

    test('a union without discriminator keeps its warning after the text', () {
      final doc = _docAbove(model('pet'), 'sealed class Plain');
      expect(doc.first, 'Either of two shapes.');
      expect(doc[1], '');
      expect(doc[2], contains('`oneOf` union with no `discriminator`'));
    });

    test('a branch is documented with its own description', () {
      expect(_docAbove(model('pet'), 'final class Cat'), ['A cat.']);
    });
  });

  group('inline union branches', () {
    test('the wrapper and each inline branch keep their own description', () {
      final source = model('choice');
      expect(
        _docAbove(source, 'sealed class Choice').first,
        'One of the inline shapes.',
      );
      expect(_docAbove(source, 'final class ChoiceVariant0'), [
        'The inline object branch.',
      ]);
      expect(_docAbove(source, 'final class ChoiceString'), [
        'The inline text branch.',
      ]);
    });
  });

  test('a titled unconstrained schema is documented by its title', () {
    expect(_docAbove(model('any_value'), 'typedef AnyValue'), ['Any value']);
  });

  group('multi-line and special characters', () {
    test('every line of a class description is a doc line', () {
      expect(_docAbove(model('notes'), 'final class Notes'), [
        'First line.',
        '',
        r'Second paragraph with a "quote", a $dollar, a \backslash and */ a comment end.',
      ]);
    });

    test('every line of a field description is a doc line', () {
      expect(_docAbove(model('notes'), 'final String? text;'), [
        'Line one',
        'line two',
        'line three',
      ]);
    });
  });
}

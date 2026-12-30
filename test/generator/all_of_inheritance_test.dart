import 'package:test/test.dart';

import 'package:dart_openapi_generator/src/model/all_of_flattening.dart';
import 'package:dart_openapi_generator/src/model/schema_object.dart';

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

  test('a required-only sibling of allOf makes the inherited property '
      'required', () {
    final child = source('required_child');
    expect(child, contains('required this.id'));
    expect(child, contains('final String id;'));
  });

  test(
    'object-only siblings of an alias to an enum keep the enum decoding',
    () {
      final holder = source('status_holder');
      expect(holder, contains('Status.fromJson'));
      expect(holder, isNot(contains('StatusAlias.fromJson')));
    },
  );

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

  test(
    'a sibling enum wins over the enum of a member for the hoisted type',
    () {
      final child = source('sibling_enum_child');
      expect(child, contains('SiblingEnumChildStatus'));
      final enumSource = source('sibling_enum_child_status');
      expect(enumSource, contains('ready'));
      expect(enumSource, isNot(contains('done')));
    },
  );

  test('additionalProperties of a member is preserved', () {
    expect(source('collar'), contains('additionalProperties'));
  });

  test('date-time values of an inherited additionalProperties map are '
      'serialized', () {
    expect(
      source('audited').replaceAll(RegExp(r'\s+'), ''),
      contains('.map((k,v)=>MapEntry(k,v.toIso8601String()))'),
    );
  });

  group('unmergeable members', () {
    test('a lone inline composition reports its own unsupported member', () {
      expect(
        generated.warnings,
        contains(allOf(contains('Stacked'), contains('array'))),
      );
    });

    test('a lone inline array member is reported', () {
      expect(
        generated.warnings,
        contains(allOf(contains('"InlineArray"'), contains('array'))),
      );
    });

    test('a lone \$ref to a named array alias is reported', () {
      expect(
        generated.warnings,
        contains(allOf(contains('"TagsWrapper"'), contains('array'))),
      );
    });

    test('a named array behind an inline nested allOf is reported', () {
      expect(
        generated.warnings,
        contains(allOf(contains('"NestedTagsWrapper"'), contains('array'))),
      );
    });

    test('a lone \$ref does not repeat the warning of its target', () {
      expect(
        generated.warnings.where((w) => w.contains('allOf member of "Mixed"')),
        hasLength(1),
      );
      expect(source('mixed_child'), contains('class MixedChild'));
      expect(
        generated.warnings.where((w) => w.contains('"MixedChild"')),
        isEmpty,
      );
    });
  });

  group('properties and required declared beside allOf', () {
    test('the schema itself keeps them next to its members', () {
      final puppy = source('puppy');
      expect(puppy, contains('required this.nickname'));
      expect(puppy, contains('required this.id'));
    });

    test('descendants inherit them', () {
      final whelp = source('whelp');
      expect(whelp, contains('required this.nickname'));
      expect(whelp, contains('required this.id'));
      expect(whelp, contains('age'));
    });

    test('a sibling property wins over a member on a name conflict', () {
      expect(source('shadow'), contains('final int id;'));
    });
  });

  group('inline allOf wrapper around a single \$ref', () {
    test('a constraint-only sibling keeps the referenced type', () {
      final holder = source('holder');
      expect(holder, contains('final Pet? pet;'));
      expect(holder, contains("Pet.fromJson(json['pet']"));
    });

    test('sibling properties get a class with those of the reference', () {
      final holder = source('holder');
      expect(holder, contains('final HolderExtended? extended;'));
      final extended = source('holder_extended');
      expect(extended, contains('final String? extra;'));
      expect(extended, contains('final String id;'));
    });
  });

  group('inherited additionalProperties next to a colliding property', () {
    test('the synthetic map takes a distinct field name', () {
      final child = source('extra_child').replaceAll(RegExp(r'\s+'), ' ');
      expect(child, contains('final String? additionalProperties;'));
      expect(child, contains('Map<String, int> additionalProperties2'));
      expect(child, contains("json['additional_properties']"));
      expect(child, contains('removeWhere'));
      expect(child, contains("Map<String, int>.of(additionalProperties2)"));
    });
  });

  test('a shared ancestor is merged once', () {
    expect(generated.warnings.where((w) => w.contains('Diamond')), isEmpty);
    expect('required this.id'.allMatches(source('diamond')), hasLength(1));
  });

  test('a diamond of 40 stacked ancestors flattens without revisiting', () {
    var node = AllOfSchema(
      name: 'A0',
      schemas: [
        ObjectSchema(
          required: const [],
          properties: [
            SchemaProperty(
              specName: 'id',
              isRequired: false,
              schema: PrimitiveSchema(primitiveType: 'string'),
            ),
          ],
        ),
      ],
    );
    for (var i = 1; i <= 40; i++) {
      node = AllOfSchema(name: 'A$i', schemas: [node, node]);
    }
    expect(flattenAllOf(node).properties.keys, ['id']);
  });

  group('flags of a property repeated across members', () {
    AllOfSchema compose(
      List<SchemaProperty> first,
      List<SchemaProperty> second,
    ) => AllOfSchema(
      name: 'Both',
      schemas: [
        ObjectSchema(required: const [], properties: first),
        ObjectSchema(required: const [], properties: second),
      ],
    );
    SchemaProperty id({bool readOnly = false, bool writeOnly = false}) =>
        SchemaProperty(
          specName: 'id',
          isRequired: false,
          schema: PrimitiveSchema(primitiveType: 'string'),
          isReadOnly: readOnly,
          isWriteOnly: writeOnly,
        );

    test('a flag declared only by a later member is kept', () {
      final merged =
          flattenAllOf(compose([id()], [id(readOnly: true)])).properties['id']!;
      expect(merged.isReadOnly, isTrue);
      expect(merged.isWriteOnly, isFalse);
    });

    test('a flag declared only by the first member is kept', () {
      final merged =
          flattenAllOf(
            compose([id(writeOnly: true)], [id()]),
          ).properties['id']!;
      expect(merged.isWriteOnly, isTrue);
      expect(merged.isReadOnly, isFalse);
    });

    test('the first declaration still supplies the schema', () {
      final first = id();
      final merged =
          flattenAllOf(
            compose([first], [id(readOnly: true)]),
          ).properties['id']!;
      expect(merged.schema, same(first.schema));
    });
  });
}

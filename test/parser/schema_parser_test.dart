import 'package:dart_openapi_generator/src/model/all_of_flattening.dart';
import 'package:dart_openapi_generator/src/model/openapi_parse_exception.dart';
import 'package:dart_openapi_generator/src/model/schema_object.dart';
import 'package:dart_openapi_generator/src/parser/ref_resolver.dart';
import 'package:dart_openapi_generator/src/parser/schema_parser.dart';
import 'package:dart_openapi_generator/src/parser/source_map.dart';
import 'package:test/test.dart';

SchemaParser _makeParser([Map<String, dynamic> doc = const {}]) {
  final sourceMap = const SourceMap.empty();
  final resolver = RefResolver(doc, sourceMap);
  return SchemaParser(sourceMap, resolver);
}

void main() {
  test('naming a parameter visits a shared composition once', () {
    // Each level refers twice to the previous one: 2^40 paths to the string.
    final parser = _makeParser({
      'components': {
        'schemas': {
          'C0': {'type': 'string'},
          for (var i = 1; i <= 40; i++)
            'C$i': {
              'allOf': [
                {r'$ref': '#/components/schemas/C${i - 1}'},
                {r'$ref': '#/components/schemas/C${i - 1}'},
              ],
            },
        },
      },
    });
    String? nameOf(Map<String, dynamic> last) =>
        parser
            .parseParameter(
              {
                'allOf': [
                  {r'$ref': '#/components/schemas/C40'},
                  last,
                ],
              },
              '#',
              'Get',
              'filter',
            )
            .name;
    expect(nameOf({'type': 'string'}), isNull);
    expect(nameOf({'type': 'object'}), 'GetFilterParameter');
  });

  test('outer additionalProperties controls extras on open allOf members', () {
    Object? extras(Object policy) {
      final parameter = _makeParser().parseParameter(
        {
          'allOf': [
            {'type': 'object'},
            {'type': 'object'},
          ],
          'additionalProperties': policy,
        },
        '#',
        'Browse',
        'filter',
      );
      return flattenAllOf(parameter as AllOfSchema).additionalProperties;
    }

    expect(extras(true), isTrue);
    expect(extras(false), isNull);
    expect(extras({'type': 'integer'}), isA<PrimitiveSchema>());
  });

  test('merged parameters respect explicit additionalProperties policies', () {
    for (final policy in [
      false,
      {'type': 'integer'},
    ]) {
      final schema =
          _makeParser().parseParameter(
                {
                  'allOf': [
                    {'type': 'object'},
                    {'type': 'object', 'additionalProperties': policy},
                  ],
                },
                '#',
                'Browse',
                'filter',
              )
              as AllOfSchema;
      expect(
        flattenAllOf(schema).additionalProperties,
        policy == false ? isNot(isTrue) : isA<PrimitiveSchema>(),
      );
    }
  });

  group('SchemaParser', () {
    group('ObjectSchema (PARSE-05)', () {
      test('type: object → ObjectSchema', () {
        final result = _makeParser().parse({
          'type': 'object',
          'properties': {},
        }, '#');
        expect(result, isA<ObjectSchema>());
      });
      test('properties without type → ObjectSchema (Pitfall 6)', () {
        final result = _makeParser().parse({
          'properties': {
            'id': {'type': 'string'},
          },
        }, '#');
        expect(result, isA<ObjectSchema>());
      });
      test('empty map (no type, no properties) → AnySchema', () {
        final result = _makeParser().parse({}, '#');
        expect(result, isA<AnySchema>());
      });
    });

    group('property constraints', () {
      SchemaProperty prop(Map<String, dynamic> schema) {
        final result =
            _makeParser().parse({
                  'type': 'object',
                  'properties': {'p': schema},
                }, '#')
                as ObjectSchema;
        return result.properties.single;
      }

      test('validation keywords are kept in spec order', () {
        final p = prop({
          'type': 'integer',
          'description': 'A score.',
          'minimum': 0,
          'maximum': 100,
          'multipleOf': 5,
        });
        expect(p.constraints, {'minimum': 0, 'maximum': 100, 'multipleOf': 5});
      });

      test('string, array and object keywords are kept', () {
        expect(
          prop({
            'type': 'string',
            'minLength': 2,
            'maxLength': 8,
            'pattern': r'^[a-z]+$',
          }).constraints,
          {'minLength': 2, 'maxLength': 8, 'pattern': r'^[a-z]+$'},
        );
        expect(
          prop({
            'type': 'array',
            'items': {'type': 'string'},
            'minItems': 1,
            'maxItems': 3,
            'uniqueItems': true,
          }).constraints,
          {'minItems': 1, 'maxItems': 3, 'uniqueItems': true},
        );
        expect(
          prop({
            'type': 'object',
            'minProperties': 1,
            'maxProperties': 4,
          }).constraints,
          {'minProperties': 1, 'maxProperties': 4},
        );
      });

      test('exclusive bounds are kept (3.0 boolean and 3.1 numeric)', () {
        expect(
          prop({
            'type': 'number',
            'minimum': 0,
            'exclusiveMinimum': true,
          }).constraints,
          {'minimum': 0, 'exclusiveMinimum': true},
        );
        expect(prop({'type': 'number', 'exclusiveMaximum': 10}).constraints, {
          'exclusiveMaximum': 10,
        });
      });

      test('no keyword → no constraints', () {
        expect(prop({'type': 'string'}).constraints, isEmpty);
      });
    });

    group('readOnly / writeOnly', () {
      test('are reported on the property', () {
        final result =
            _makeParser().parse({
                  'type': 'object',
                  'required': ['id', 'password', 'email'],
                  'properties': {
                    'id': {'type': 'string', 'readOnly': true},
                    'password': {'type': 'string', 'writeOnly': true},
                    'email': {'type': 'string'},
                  },
                }, '#')
                as ObjectSchema;
        final byName = {for (final p in result.properties) p.specName: p};
        expect(byName['id']!.isReadOnly, isTrue);
        expect(byName['id']!.isWriteOnly, isFalse);
        expect(byName['password']!.isWriteOnly, isTrue);
        expect(byName['password']!.isReadOnly, isFalse);
        expect(byName['email']!.isReadOnly, isFalse);
        expect(byName['email']!.isWriteOnly, isFalse);
      });
    });

    group('readOnly / writeOnly through a \$ref', () {
      test('a property referencing a flagged component carries the flags', () {
        final result =
            _makeParser({
                  'components': {
                    'schemas': {
                      'Id': {'type': 'string', 'readOnly': true},
                      'Secret': {'type': 'string', 'writeOnly': true},
                      'Plain': {'type': 'string'},
                      'Alias': {r'$ref': '#/components/schemas/Id'},
                    },
                  },
                }).parse({
                  'type': 'object',
                  'properties': {
                    'id': {r'$ref': '#/components/schemas/Id'},
                    'alias': {r'$ref': '#/components/schemas/Alias'},
                    'secret': {r'$ref': '#/components/schemas/Secret'},
                    'plain': {r'$ref': '#/components/schemas/Plain'},
                    'own': {
                      r'$ref': '#/components/schemas/Plain',
                      'readOnly': true,
                    },
                  },
                }, '#')
                as ObjectSchema;
        final byName = {for (final p in result.properties) p.specName: p};
        expect(byName['id']!.isReadOnly, isTrue);
        expect(byName['alias']!.isReadOnly, isTrue);
        expect(byName['secret']!.isWriteOnly, isTrue);
        expect(byName['plain']!.isReadOnly, isFalse);
        expect(byName['plain']!.isWriteOnly, isFalse);
        expect(byName['own']!.isReadOnly, isTrue);
      });
    });

    group('readOnly / writeOnly through an allOf wrapper', () {
      test('a wrapper around a flagged component carries the flags', () {
        final result =
            _makeParser({
                  'components': {
                    'schemas': {
                      'Id': {'type': 'string', 'readOnly': true},
                      'Secret': {'type': 'string', 'writeOnly': true},
                      'Plain': {'type': 'string'},
                      'Alias': {
                        'allOf': [
                          {r'$ref': '#/components/schemas/Id'},
                        ],
                      },
                    },
                  },
                }).parse({
                  'type': 'object',
                  'required': ['id'],
                  'properties': {
                    'id': {
                      'allOf': [
                        {r'$ref': '#/components/schemas/Id'},
                      ],
                    },
                    'alias': {r'$ref': '#/components/schemas/Alias'},
                    'secret': {
                      'allOf': [
                        {r'$ref': '#/components/schemas/Secret'},
                      ],
                    },
                    'plain': {
                      'allOf': [
                        {r'$ref': '#/components/schemas/Plain'},
                      ],
                    },
                  },
                }, '#')
                as ObjectSchema;
        final byName = {for (final p in result.properties) p.specName: p};
        expect(byName['id']!.isReadOnly, isTrue);
        expect(byName['alias']!.isReadOnly, isTrue);
        expect(byName['secret']!.isWriteOnly, isTrue);
        expect(byName['plain']!.isReadOnly, isFalse);
        expect(byName['plain']!.isWriteOnly, isFalse);
      });

      test('a self-referencing allOf wrapper terminates', () {
        final result =
            _makeParser({
                  'components': {
                    'schemas': {
                      'Loop': {
                        'allOf': [
                          {r'$ref': '#/components/schemas/Loop'},
                        ],
                      },
                    },
                  },
                }).parse({
                  'type': 'object',
                  'properties': {
                    'loop': {r'$ref': '#/components/schemas/Loop'},
                  },
                }, '#')
                as ObjectSchema;
        expect(result.properties.single.isReadOnly, isFalse);
      });

      test('allOf siblings of a \$ref, ignored by parsing, add no flag', () {
        final result =
            _makeParser({
                  'components': {
                    'schemas': {
                      'Plain': {'type': 'string'},
                    },
                  },
                }).parse({
                  'type': 'object',
                  'properties': {
                    'p': {
                      r'$ref': '#/components/schemas/Plain',
                      'allOf': [
                        {'readOnly': true},
                      ],
                    },
                  },
                }, '#')
                as ObjectSchema;
        expect(result.properties.single.isReadOnly, isFalse);
      });
    });

    group('OneOfSchema', () {
      test('multi-branch oneOf → OneOfSchema', () {
        final result = _makeParser().parse({
          'oneOf': [
            {'type': 'string'},
            {'type': 'integer'},
          ],
        }, '#');
        expect(result, isA<OneOfSchema>());
      });

      test('single-branch inline oneOf collapses to the branch', () {
        // A path parameter declared as oneOf: [{type: string}] is a String —
        // wrapping it in a sealed class with one case helps nobody.
        final result = _makeParser().parse({
          'oneOf': [
            {'type': 'string'},
          ],
        }, '#');
        expect(result, isA<PrimitiveSchema>());
        expect((result as PrimitiveSchema).primitiveType, 'string');
      });

      test(
        'collapsed single-branch oneOf yields the branch, not a wrapper',
        () {
          // The branch keeps its own shape and metadata; nothing is re-wrapped.
          final result = _makeParser().parse({
            'oneOf': [
              {
                'type': 'array',
                'items': {'type': 'integer'},
                'description': 'the branch description',
              },
            ],
          }, '#');
          expect(result, isNot(isA<OneOfSchema>()));
          expect(result, isA<ArraySchema>());
          expect((result as ArraySchema).items, isA<PrimitiveSchema>());
          expect(result.description, 'the branch description');
        },
      );

      test('collapse carries the wrapper description onto a bare branch', () {
        final result = _makeParser().parse({
          'description': 'the wrapper description',
          'oneOf': [
            {'type': 'string', 'format': 'uuid'},
          ],
        }, '#');
        expect(result, isA<PrimitiveSchema>());
        final s = result as PrimitiveSchema;
        expect(s.description, 'the wrapper description');
        // Rebuilding the branch must not drop its other fields.
        expect(s.primitiveType, 'string');
        expect(s.format, 'uuid');
      });

      test('collapse keeps the branch description when it has one', () {
        final result = _makeParser().parse({
          'description': 'the wrapper description',
          'oneOf': [
            {'type': 'string', 'description': 'the branch description'},
          ],
        }, '#');
        expect(
          (result as PrimitiveSchema).description,
          'the branch description',
        );
      });

      test('collapse carries the wrapper description onto a nested oneOf', () {
        // The only branch is itself an inline union: collapsing must keep its
        // variants and hand it the wrapper description.
        final result = _makeParser().parse({
          'description': 'the wrapper description',
          'oneOf': [
            {
              'oneOf': [
                {'type': 'string'},
                {'type': 'integer'},
              ],
            },
          ],
        }, '#');
        expect(result, isA<OneOfSchema>());
        final union = result as OneOfSchema;
        expect(union.description, 'the wrapper description');
        expect(union.variants, hasLength(2));
        expect(
          union.variants.map((v) => (v as PrimitiveSchema).primitiveType),
          ['string', 'integer'],
        );
      });

      test(r'collapse does not overwrite the description of a $ref branch', () {
        final result = _makeParser({
          'components': {
            'schemas': {
              'Bar': {
                'type': 'object',
                'properties': <String, dynamic>{},
                'description': 'the component description',
              },
            },
          },
        }).parse({
          'description': 'the wrapper description',
          'oneOf': [
            {r'$ref': '#/components/schemas/Bar'},
          ],
        }, '#');
        expect(result, isA<ObjectSchema>());
        expect(result.name, 'Bar');
        expect(result.description, 'the component description');
      });

      test('single-branch named oneOf is preserved', () {
        // Collapsing '#/components/schemas/Foo: {oneOf: [Bar]}' would make the
        // Foo component disappear from the generated API.
        final result = _makeParser().parseWithName(
          {
            'oneOf': [
              {'type': 'object', 'properties': <String, dynamic>{}},
            ],
          },
          '#',
          'Foo',
        );
        expect(result, isA<OneOfSchema>());
        expect(result.name, 'Foo');
      });

      test('single-branch oneOf with a discriminator is preserved', () {
        final result = _makeParser().parse({
          'oneOf': [
            {
              'type': 'object',
              'properties': {
                'kind': {'type': 'string'},
              },
            },
          ],
          'discriminator': {'propertyName': 'kind'},
        }, '#');
        expect(result, isA<OneOfSchema>());
      });
    });

    group('EnumSchema (PARSE-05)', () {
      test('enum key → EnumSchema', () {
        final result = _makeParser().parse({
          'type': 'string',
          'enum': ['ACTIVE', 'INACTIVE'],
        }, '#');
        expect(result, isA<EnumSchema>());
        expect((result as EnumSchema).values, equals(['ACTIVE', 'INACTIVE']));
      });
    });

    group('EnumSchema value type', () {
      EnumSchema parseEnum(Map<String, dynamic> raw) =>
          _makeParser().parse(raw, '#') as EnumSchema;

      test('integer values without a type → integer', () {
        expect(
          parseEnum({
            'enum': [1, 2, 3],
          }).enumType,
          'integer',
        );
      });
      test('boolean values without a type → boolean', () {
        expect(
          parseEnum({
            'enum': [true, false],
          }).enumType,
          'boolean',
        );
      });
      test('integers mixed with fractions without a type → number', () {
        expect(
          parseEnum({
            'enum': [0.5, 1],
          }).enumType,
          'number',
        );
      });
      test('string values without a type → string', () {
        expect(
          parseEnum({
            'enum': ['a', 'b'],
          }).enumType,
          'string',
        );
      });
      test('a declared type wins over the values', () {
        expect(
          parseEnum({
            'type': 'number',
            'enum': [1, 2],
          }).enumType,
          'number',
        );
      });
      test('type array takes its non-null member', () {
        final schema = parseEnum({
          'type': ['integer', 'null'],
          'enum': [1, 2],
        });
        expect(schema.enumType, 'integer');
        expect(schema.isNullable, isTrue);
      });
      test('null value makes the enum nullable and is not a constant', () {
        final schema = parseEnum({
          'type': ['integer', 'null'],
          'enum': [1, 2, null],
        });
        expect(schema.values, [1, 2]);
        expect(schema.isNullable, isTrue);
      });
      test('null value without a type makes the enum nullable', () {
        final schema = parseEnum({
          'enum': [1, null],
        });
        expect(schema.enumType, 'integer');
        expect(schema.values, [1]);
        expect(schema.isNullable, isTrue);
      });
      test('integral doubles of an integer enum become integers', () {
        final schema = parseEnum({
          'type': ['integer', 'null'],
          'enum': [1.0, 2.0],
        });
        expect(schema.enumType, 'integer');
        expect(schema.values, [1, 2]);
        expect(schema.values.every((v) => v is int), isTrue);
      });
      test('a null member does not make a non-null type nullable', () {
        final schema = parseEnum({
          'type': 'integer',
          'enum': [1, null],
        });
        expect(schema.values, [1]);
        expect(schema.isNullable, isFalse);
      });
      test('nullable: true lets a null member make the enum nullable', () {
        final schema = parseEnum({
          'type': 'integer',
          'nullable': true,
          'enum': [1, null],
        });
        expect(schema.isNullable, isTrue);
      });
      test('an enum of only null with a non-null type parses the type', () {
        final schema = _makeParser().parse({
          'type': 'integer',
          'enum': [null],
        }, '#');
        expect(schema, isA<PrimitiveSchema>());
        expect((schema as PrimitiveSchema).primitiveType, 'integer');
      });
      test('an enum of only null in a nullable type is the null schema', () {
        final schema = _makeParser().parse({
          'type': ['integer', 'null'],
          'enum': [null],
        }, '#');
        expect(schema, isA<NullSchema>());
      });
      test('an enum of only null is the null schema', () {
        final schema = _makeParser().parse({
          'enum': [null],
        }, '#');
        expect(schema, isA<NullSchema>());
      });
      test('mixed value types are reported', () {
        expect(
          () => parseEnum({
            'enum': [1, 'two', true],
          }),
          throwsA(
            isA<OpenApiParseException>().having(
              (e) => e.message,
              'message',
              allOf(contains('mixes'), contains('integer'), contains('string')),
            ),
          ),
        );
      });
    });

    group('PrimitiveSchema (PARSE-05)', () {
      test('type: string → PrimitiveSchema', () {
        final r = _makeParser().parse({'type': 'string'}, '#');
        expect(r, isA<PrimitiveSchema>());
        expect((r as PrimitiveSchema).primitiveType, equals('string'));
      });
      test('type: integer with format → PrimitiveSchema with format', () {
        final r = _makeParser().parse({
          'type': 'integer',
          'format': 'int64',
        }, '#');
        expect((r as PrimitiveSchema).format, equals('int64'));
      });
    });

    group('ArraySchema (PARSE-05)', () {
      test('type: array → ArraySchema', () {
        final r = _makeParser().parse({
          'type': 'array',
          'items': {'type': 'string'},
        }, '#');
        expect(r, isA<ArraySchema>());
        expect((r as ArraySchema).items, isA<PrimitiveSchema>());
      });
    });

    group('NullSchema (PARSE-05)', () {
      test('type: null → NullSchema', () {
        final r = _makeParser().parse({'type': 'null'}, '#');
        expect(r, isA<NullSchema>());
      });
    });

    group('anyOf', () {
      const petDoc = {
        'components': {
          'schemas': {
            'Pet': {
              'type': 'object',
              'properties': {
                'name': {'type': 'string'},
              },
            },
            'Cat': {
              'type': 'object',
              'properties': {
                'kind': {'type': 'string'},
              },
            },
            'Dog': {
              'type': 'object',
              'properties': {
                'kind': {'type': 'string'},
              },
            },
          },
        },
      };

      test('non-list anyOf reports its pointer', () {
        expect(
          () => _makeParser().parse({'anyOf': false}, '#'),
          throwsA(
            isA<OpenApiParseException>().having(
              (e) => e.jsonPointer,
              'pointer',
              '#/anyOf',
            ),
          ),
        );
      });

      test('anyOf rejects mixed nullable styles', () {
        expect(
          () => _makeParser().parse({
            'type': ['string', 'null'],
            'nullable': true,
            'anyOf': [
              {'type': 'string'},
            ],
          }, '#'),
          throwsA(isA<OpenApiParseException>()),
        );
      });

      test('null-only sibling type intersects anyOf before collapse', () {
        for (final type in [
          'null',
          ['null'],
        ]) {
          SchemaObject parse(List<Object> branches) =>
              _makeParser().parse({'type': type, 'anyOf': branches}, '#');
          expect(
            parse([
              {'type': 'string'},
              {'type': 'null'},
            ]),
            isA<NullSchema>(),
          );
          expect(
            parse([
              {'type': 'string', 'nullable': true},
            ]),
            isA<NullSchema>(),
          );
          expect(
            () => parse([
              {'type': 'string'},
            ]),
            throwsA(isA<OpenApiParseException>()),
          );
        }
      });

      test(
        'numeric unions respect integer constraints and numeric enum values',
        () {
          final parser = _makeParser();
          final integer =
              parser.parse({
                    'type': 'integer',
                    'anyOf': [
                      {'type': 'integer'},
                      {'type': 'number'},
                    ],
                  }, '#')
                  as PrimitiveSchema;
          expect(integer.primitiveType, 'integer');
          final values =
              parser.parse({
                    'type': ['integer', 'number'],
                    'enum': [1, 2.5],
                  }, '#')
                  as EnumSchema;
          expect(values.enumType, 'number');
        },
      );

      test(
        'a non-null sibling constraint does not change the referenced component',
        () {
          final parser = _makeParser({
            'components': {
              'schemas': {
                'MaybeText': {
                  'type': ['string', 'null'],
                },
              },
            },
          });
          const ref = {r'$ref': '#/components/schemas/MaybeText'};
          final text = parser.parse({
            'type': 'string',
            'anyOf': [ref],
          }, '#');
          expect(text.name, 'MaybeText');
          expect(text.isNullable, isFalse);
          expect(parser.parse(ref, '#').isNullable, isTrue);
        },
      );

      test('multi-branch anyOf → OneOfSchema without discriminator', () {
        final result = _makeParser().parse({
          'anyOf': [
            {'type': 'string'},
            {'type': 'integer'},
          ],
        }, '#');
        expect(result, isA<OneOfSchema>());
        final union = result as OneOfSchema;
        expect(union.variants, hasLength(2));
        expect(union.discriminatorPropertyName, isNull);
        expect(union.isNullable, isFalse);
      });

      test('anyOf [T, null] → nullable T', () {
        final result = _makeParser().parse({
          'anyOf': [
            {'type': 'string', 'format': 'date'},
            {'type': 'null'},
          ],
          'description': 'the wrapper description',
        }, '#');
        expect(result, isA<PrimitiveSchema>());
        final s = result as PrimitiveSchema;
        expect(s.isNullable, isTrue);
        expect(s.format, 'date');
        expect(s.description, 'the wrapper description');
      });

      test(r'anyOf [$ref, null] → nullable reference, component untouched', () {
        final parser = _makeParser(petDoc);
        final result = parser.parse({
          'anyOf': [
            {r'$ref': '#/components/schemas/Pet'},
            {'type': 'null'},
          ],
        }, '#');
        expect(result, isA<AllOfSchema>());
        final wrapper = result as AllOfSchema;
        expect(wrapper.name, 'Pet');
        expect(wrapper.isNullable, isTrue);
        expect(wrapper.schemas.single.isNullable, isFalse);
      });

      test(r'anyOf [$ref] without null → non-nullable reference', () {
        final result = _makeParser(petDoc).parse({
          'anyOf': [
            {r'$ref': '#/components/schemas/Pet'},
          ],
        }, '#');
        expect(result.name, 'Pet');
        expect(result.isNullable, isFalse);
      });

      test('anyOf [A, B, null] → nullable OneOfSchema of A and B', () {
        final result = _makeParser().parse({
          'anyOf': [
            {'type': 'string'},
            {'type': 'integer'},
            {'type': 'null'},
          ],
        }, '#');
        expect(result, isA<OneOfSchema>());
        final union = result as OneOfSchema;
        expect(union.variants, hasLength(2));
        expect(union.variants, everyElement(isA<PrimitiveSchema>()));
        expect(union.isNullable, isTrue);
      });

      test('named single-branch anyOf is kept as a union', () {
        // Collapsing '#/components/schemas/Foo: {anyOf: [Bar]}' would make Foo
        // disappear, exactly as for oneOf.
        final result = _makeParser().parse(
          {
            'anyOf': [
              {'type': 'string'},
            ],
          },
          '#/components/schemas/Foo',
          name: 'Foo',
        );
        expect(result, isA<OneOfSchema>());
        expect(result.name, 'Foo');
      });

      test(r'named anyOf [$ref, null] collapses like the 3.0 idiom', () {
        // 'Foo: {anyOf: [{$ref: Pet}, {type: null}]}' is the 3.1 spelling of
        // 'Foo: {allOf: [{$ref: Pet}], nullable: true}': a nullable Pet.
        final parser = _makeParser(petDoc);
        final anyOf = parser.parse(
          {
            'anyOf': [
              {r'$ref': '#/components/schemas/Pet'},
              {'type': 'null'},
            ],
          },
          '#/components/schemas/Foo',
          name: 'Foo',
        );
        final allOf = parser.parse(
          {
            'allOf': [
              {r'$ref': '#/components/schemas/Pet'},
            ],
            'nullable': true,
          },
          '#/components/schemas/Bar',
          name: 'Bar',
        );
        for (final result in [anyOf, allOf]) {
          expect(result, isA<AllOfSchema>());
          expect(result.name, 'Pet');
          expect(result.isNullable, isTrue);
          expect((result as AllOfSchema).schemas.single.isNullable, isFalse);
        }
      });

      test(r'named anyOf [$ref] without null is kept as a union', () {
        final result = _makeParser(petDoc).parse(
          {
            'anyOf': [
              {r'$ref': '#/components/schemas/Pet'},
            ],
          },
          '#/components/schemas/Foo',
          name: 'Foo',
        );
        expect(result, isA<OneOfSchema>());
        expect(result.name, 'Foo');
        expect(result.isNullable, isFalse);
      });

      test('nullable: true on anyOf makes the result nullable', () {
        final parser = _makeParser(petDoc);
        final ref = parser.parse({
          'anyOf': [
            {r'$ref': '#/components/schemas/Pet'},
          ],
          'nullable': true,
        }, '#');
        expect(ref, isA<AllOfSchema>());
        expect(ref.name, 'Pet');
        expect(ref.isNullable, isTrue);

        final primitive = parser.parse({
          'anyOf': [
            {'type': 'string'},
          ],
          'nullable': true,
        }, '#');
        expect(primitive, isA<PrimitiveSchema>());
        expect(primitive.isNullable, isTrue);

        final union = parser.parse({
          'anyOf': [
            {r'$ref': '#/components/schemas/Cat'},
            {r'$ref': '#/components/schemas/Dog'},
          ],
          'nullable': true,
        }, '#');
        expect(union, isA<OneOfSchema>());
        expect(union.isNullable, isTrue);
        expect((union as OneOfSchema).isAnyOf, isTrue);
      });

      test(r'array items anyOf [$ref, null] → nullable item', () {
        final result = _makeParser(petDoc).parse({
          'type': 'array',
          'items': {
            'anyOf': [
              {r'$ref': '#/components/schemas/Pet'},
              {'type': 'null'},
            ],
          },
        }, '#');
        expect(result, isA<ArraySchema>());
        final items = (result as ArraySchema).items;
        expect(items.name, 'Pet');
        expect(items.isNullable, isTrue);
      });

      group('integer | number → num', () {
        test('anyOf [integer, number, null] → nullable num', () {
          final result = _makeParser().parse({
            'anyOf': [
              {'type': 'integer'},
              {'type': 'number'},
              {'type': 'null'},
            ],
            'description': 'int | float',
          }, '#');
          expect(result, isA<PrimitiveSchema>());
          final s = result as PrimitiveSchema;
          expect(s.primitiveType, numericPrimitiveType);
          expect(s.isNullable, isTrue);
          expect(s.description, 'int | float');
        });

        test('oneOf [integer, number] → num', () {
          final result = _makeParser().parse({
            'oneOf': [
              {'type': 'integer'},
              {'type': 'number'},
            ],
          }, '#');
          expect(
            (result as PrimitiveSchema).primitiveType,
            numericPrimitiveType,
          );
        });

        test('order does not matter and nullability is optional', () {
          final result = _makeParser().parse({
            'anyOf': [
              {'type': 'number'},
              {'type': 'integer'},
            ],
          }, '#');
          expect(
            (result as PrimitiveSchema).primitiveType,
            numericPrimitiveType,
          );
          expect(result.isNullable, isFalse);
        });

        test('a sibling integer type keeps a decimal union an integer', () {
          SchemaObject parse(String keyword, Object? type) =>
              _makeParser().parse({
                if (type != null) 'type': type,
                keyword: [
                  {'type': 'integer'},
                  {'type': 'number', 'format': 'decimal'},
                ],
              }, '#');
          for (final keyword in ['anyOf', 'oneOf']) {
            for (final type in [
              'integer',
              ['integer', 'null'],
            ]) {
              final result = parse(keyword, type);
              expect(result, isA<PrimitiveSchema>(), reason: '$keyword $type');
              expect((result as PrimitiveSchema).primitiveType, 'integer');
            }
            for (final type in [
              null,
              'number',
              ['integer', 'number'],
            ]) {
              expect(
                parse(keyword, type),
                isA<OneOfSchema>(),
                reason: '$keyword $type',
              );
            }
          }
        });

        test('a named component is a named num', () {
          final result = _makeParser().parse(
            {
              'anyOf': [
                {'type': 'integer'},
                {'type': 'number'},
                {'type': 'null'},
              ],
            },
            '#/components/schemas/Score',
            name: 'Score',
          );
          expect(result, isA<PrimitiveSchema>());
          expect(result.name, 'Score');
          expect(result.isNullable, isTrue);
        });

        test('type: [integer, number, null] → nullable num', () {
          final result = _makeParser().parse({
            'type': ['integer', 'number', 'null'],
          }, '#');
          expect(
            (result as PrimitiveSchema).primitiveType,
            numericPrimitiveType,
          );
          expect(result.isNullable, isTrue);
        });

        test('type: [number, integer] → num', () {
          final result = _makeParser().parse({
            'type': ['number', 'integer'],
          }, '#');
          expect(
            (result as PrimitiveSchema).primitiveType,
            numericPrimitiveType,
          );
          expect(result.isNullable, isFalse);
        });

        test('another branch keeps the union', () {
          final result = _makeParser().parse({
            'anyOf': [
              {'type': 'integer'},
              {'type': 'number'},
              {'type': 'string'},
            ],
          }, '#');
          expect(result, isA<OneOfSchema>());
        });

        test(
          'a numeric type array next to a non-numeric branch keeps the union',
          () {
            for (final other in ['string', 'boolean']) {
              final result = _makeParser().parse({
                'anyOf': [
                  {
                    'type': ['integer', 'number'],
                  },
                  {'type': other},
                ],
              }, '#');
              expect(result, isA<OneOfSchema>(), reason: other);
            }
          },
        );

        test('integer alone or number alone is not a num', () {
          final result = _makeParser().parse({
            'anyOf': [
              {'type': 'integer'},
              {'type': 'integer', 'format': 'int64'},
            ],
          }, '#');
          expect(result, isA<OneOfSchema>());
        });
      });

      test('a branch that accepts null makes the anyOf nullable', () {
        final parser = _makeParser(petDoc);
        for (final branch in [
          {
            'type': ['string', 'null'],
          },
          {'type': 'string', 'nullable': true},
        ]) {
          final result = parser.parse({
            'anyOf': [
              {r'$ref': '#/components/schemas/Cat'},
              branch,
            ],
          }, '#');
          expect(result, isA<OneOfSchema>(), reason: '$branch');
          expect(result.isNullable, isTrue, reason: '$branch');
        }
      });

      test('the keyword getter names the spec keyword', () {
        final parser = _makeParser();
        const branches = [
          {'type': 'string'},
          {'type': 'boolean'},
        ];
        expect(
          (parser.parse({'anyOf': branches}, '#') as OneOfSchema).keyword,
          'anyOf',
        );
        expect(
          (parser.parse({'oneOf': branches}, '#') as OneOfSchema).keyword,
          'oneOf',
        );
      });

      test('oneOf [integer, number, null] → nullable num', () {
        final result = _makeParser().parse({
          'oneOf': [
            {'type': 'integer'},
            {'type': 'number'},
            {'type': 'null'},
          ],
        }, '#');
        expect(result, isA<PrimitiveSchema>());
        expect((result as PrimitiveSchema).primitiveType, numericPrimitiveType);
        expect(result.isNullable, isTrue);
      });

      test('a type next to the anyOf that excludes null wins', () {
        final parser = _makeParser();
        Map<String, dynamic> withType(Object? type) => {
          if (type != null) 'type': type,
          'anyOf': [
            {
              'type': 'object',
              'properties': {
                'y': {'type': 'string'},
              },
            },
            {'type': 'null'},
          ],
        };
        expect(parser.parse(withType('object'), '#').isNullable, isFalse);
        expect(
          parser.parse(withType(['object', 'null']), '#').isNullable,
          isTrue,
        );
        expect(parser.parse(withType(null), '#').isNullable, isTrue);
        // OpenAPI 3.0: nullable: true lets null through whatever the type.
        expect(
          parser.parse({
            ...withType('object'),
            'nullable': true,
          }, '#').isNullable,
          isTrue,
        );
      });

      test('a discriminator error points at the spec index, past null '
          'branches', () {
        expect(
          () => _makeParser(petDoc).parse({
            'anyOf': [
              {'type': 'null'},
              {r'$ref': '#/components/schemas/Cat'},
              {r'$ref': '#/components/schemas/Pet'},
            ],
            'discriminator': {'propertyName': 'kind'},
          }, '#'),
          throwsA(
            isA<OpenApiParseException>()
                .having((e) => e.jsonPointer, 'jsonPointer', '#/anyOf/2')
                .having((e) => e.message, 'message', contains('index 2')),
          ),
        );
      });

      test('a oneOf is not marked as anyOf', () {
        final result = _makeParser().parse({
          'oneOf': [
            {'type': 'string'},
            {'type': 'integer'},
          ],
        }, '#');
        expect((result as OneOfSchema).isAnyOf, isFalse);
      });

      test('anyOf [null] → NullSchema', () {
        final result = _makeParser().parse({
          'anyOf': [
            {'type': 'null'},
          ],
        }, '#');
        expect(result, isA<NullSchema>());
      });

      test('anyOf with a discriminator keeps it', () {
        final result = _makeParser(petDoc).parse({
          'anyOf': [
            {r'$ref': '#/components/schemas/Cat'},
            {r'$ref': '#/components/schemas/Dog'},
          ],
          'discriminator': {'propertyName': 'kind'},
        }, '#');
        expect(result, isA<OneOfSchema>());
        expect((result as OneOfSchema).discriminatorPropertyName, 'kind');
      });

      test('discriminator missing on a branch → error points at anyOf', () {
        expect(
          () => _makeParser(petDoc).parse({
            'anyOf': [
              {r'$ref': '#/components/schemas/Cat'},
              {r'$ref': '#/components/schemas/Pet'},
            ],
            'discriminator': {'propertyName': 'kind'},
          }, '#'),
          throwsA(
            isA<OpenApiParseException>()
                .having((e) => e.jsonPointer, 'jsonPointer', '#/anyOf/1')
                .having((e) => e.message, 'message', startsWith('anyOf')),
          ),
        );
      });

      test('anyOf [null] beside a type that excludes null → throws', () {
        expect(
          () => _makeParser().parse({
            'type': 'string',
            'anyOf': [
              {'type': 'null'},
            ],
          }, '#'),
          throwsA(
            isA<OpenApiParseException>()
                .having((e) => e.jsonPointer, 'jsonPointer', '#')
                .having((e) => e.message, 'message', contains('no value')),
          ),
        );
      });

      test('a boolean branch → error at the branch, for anyOf and oneOf', () {
        for (final keyword in ['anyOf', 'oneOf']) {
          expect(
            () => _makeParser().parse({
              keyword: [
                {'type': 'string'},
                true,
              ],
            }, '#'),
            throwsA(
              isA<OpenApiParseException>()
                  .having((e) => e.jsonPointer, 'jsonPointer', '#/$keyword/1')
                  .having((e) => e.message, 'message', contains('`true`')),
            ),
          );
        }
      });

      test('a type that excludes null keeps a collapsed branch non-null', () {
        final result = _makeParser().parse({
          'type': 'string',
          'anyOf': [
            {
              'type': ['string', 'null'],
            },
            {'type': 'null'},
          ],
        }, '#');
        expect(result, isA<PrimitiveSchema>());
        expect(result.isNullable, isFalse);
      });

      test('a type that excludes null keeps a num non-null', () {
        final result = _makeParser().parse({
          'type': ['integer', 'number'],
          'anyOf': [
            {
              'type': ['integer', 'null'],
            },
            {'type': 'number'},
          ],
        }, '#');
        expect(
          result,
          isA<PrimitiveSchema>().having(
            (s) => s.primitiveType,
            'primitiveType',
            numericPrimitiveType,
          ),
        );
        expect(result.isNullable, isFalse);
      });

      test('empty anyOf → throws', () {
        expect(
          () => _makeParser().parse({'anyOf': []}, '#'),
          throwsA(
            isA<OpenApiParseException>().having(
              (e) => e.message,
              'message',
              contains('"anyOf" must be a non-empty list'),
            ),
          ),
        );
      });
    });

    group('Digit-leading schema name', () {
      test('is accepted: the name registry prefixes it', () {
        final schema = _makeParser().parse(
          {'type': 'object', 'properties': {}},
          '#',
          name: '2FactorAuth',
        );
        expect(schema, isA<ObjectSchema>());
      });
    });

    group('additionalProperties', () {
      test('additionalProperties: true → bool true on ObjectSchema', () {
        final r = _makeParser().parse({
          'type': 'object',
          'properties': {},
          'additionalProperties': true,
        }, '#');
        expect((r as ObjectSchema).additionalProperties, isTrue);
      });
      test('additionalProperties: false → bool false', () {
        final r = _makeParser().parse({
          'type': 'object',
          'properties': {},
          'additionalProperties': false,
        }, '#');
        expect((r as ObjectSchema).additionalProperties, isFalse);
      });
      test('additionalProperties as schema → SchemaObject', () {
        final r = _makeParser().parse({
          'type': 'object',
          'properties': {},
          'additionalProperties': {'type': 'string'},
        }, '#');
        expect(
          (r as ObjectSchema).additionalProperties,
          isA<PrimitiveSchema>(),
        );
      });
    });

    group('allOf single-ref nullable wrapper (PARSE-06)', () {
      final doc = {
        'components': {
          'schemas': {
            'StopJTO': {'type': 'object', 'properties': {}},
          },
        },
      };

      test(
        r'single $ref + nullable:true → AllOfSchema with resolved name and isNullable',
        () {
          final result = _makeParser(doc).parse({
            'type': 'object',
            'allOf': [
              {r'$ref': '#/components/schemas/StopJTO'},
            ],
            'nullable': true,
          }, '#/components/schemas/Stop');
          expect(result, isA<AllOfSchema>());
          final s = result as AllOfSchema;
          expect(s.name, equals('StopJTO'));
          expect(s.isNullable, isTrue);
        },
      );

      test(
        r'single $ref, no nullable → AllOfSchema with resolved name, isNullable=false',
        () {
          final result = _makeParser(doc).parse({
            'type': 'object',
            'allOf': [
              {r'$ref': '#/components/schemas/StopJTO'},
            ],
          }, '#/components/schemas/Stop');
          expect(result, isA<AllOfSchema>());
          final s = result as AllOfSchema;
          expect(s.name, equals('StopJTO'));
          expect(s.isNullable, isFalse);
        },
      );

      test(
        r'two $refs → AllOfSchema with outer name only (multi-ref unchanged)',
        () {
          final doc2 = {
            'components': {
              'schemas': {
                'A': {'type': 'object', 'properties': {}},
                'B': {'type': 'object', 'properties': {}},
              },
            },
          };
          final result = _makeParser(doc2).parse(
            {
              'allOf': [
                {r'$ref': '#/components/schemas/A'},
                {r'$ref': '#/components/schemas/B'},
              ],
            },
            '#',
            name: 'Combined',
          );
          expect(result, isA<AllOfSchema>());
          expect((result as AllOfSchema).name, equals('Combined'));
        },
      );
    });
  });
}

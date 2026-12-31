import 'package:dart_openapi_generator/src/date_time_converter.dart';
import 'package:dart_openapi_generator/src/generator/model_generator.dart';
import 'package:dart_openapi_generator/src/layout/model_layout.dart';
import 'package:dart_openapi_generator/src/layout/one_of_plan.dart';
import 'package:dart_openapi_generator/src/model/schema_object.dart';
import 'package:dart_openapi_generator/src/model/spec_document.dart';
import 'package:dart_openapi_generator/src/model_class_modifier.dart';
import 'package:dart_openapi_generator/src/name_registry/name_registry.dart';
import 'package:dart_openapi_generator/src/unknown_discriminator.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';

SpecDocument _makeDoc({Map<String, SchemaObject> schemas = const {}}) =>
    SpecDocument(
      specVersion: '3.0.3',
      title: 'Test',
      baseUrl: '',
      schemas: schemas,
      operations: const [],
      securitySchemes: const {},
    );

ModelGenerator _makeGen(
  SpecDocument doc, {
  ModelClassModifier modelClassModifier = ModelClassModifier.final$,
  Set<String> lenientWrappers = const {},
}) {
  final plan = OneOfPlan.build(doc, lenientWrappers: lenientWrappers);
  final registry = buildNameRegistry(doc, oneOfPlan: plan);
  return ModelGenerator(
    registry,
    ModelLayout.build(doc, registry, oneOfPlan: plan),
    DateTimeConverter.iso8601,
    modelClassModifier: modelClassModifier,
  );
}

String _source(
  SpecDocument doc,
  String filename, {
  ModelClassModifier modelClassModifier = ModelClassModifier.final$,
  Set<String> lenientWrappers = const {},
}) {
  final gen = _makeGen(
    doc,
    modelClassModifier: modelClassModifier,
    lenientWrappers: lenientWrappers,
  );
  final result = gen.generate(doc);
  return result[filename] ??
      (throw StateError('File not found: $filename. Got: ${result.keys}'));
}

/// Maps every public declaration in [files] to the file declaring it.
///
/// Fails as soon as a name is declared twice: two declarations of the same
/// name mean ambiguous_export on the barrel.
Map<String, String> _declarationOwners(Map<String, String> files) {
  final declPattern = RegExp(
    r'^(?:sealed |final |abstract )*(?:class|enum) (\w+)',
    multiLine: true,
  );
  final owner = <String, String>{};

  for (final entry in files.entries) {
    for (final match in declPattern.allMatches(entry.value)) {
      final name = match.group(1)!;
      if (name.startsWith('_')) continue;
      expect(
        owner,
        isNot(contains(name)),
        reason: '$name is declared in both ${owner[name]} and ${entry.key}',
      );
      owner[name] = entry.key;
    }
  }
  return owner;
}

// --- oneOf fixtures -------------------------------------------------------

const _radius = SchemaProperty(
  specName: 'radius',
  schema: PrimitiveSchema(primitiveType: 'number'),
  isRequired: true,
);
const _side = SchemaProperty(
  specName: 'side',
  schema: PrimitiveSchema(primitiveType: 'number'),
  isRequired: true,
);

const _circle = ObjectSchema(
  name: 'Circle',
  properties: [_radius],
  required: ['radius'],
);
const _square = ObjectSchema(
  name: 'Square',
  properties: [_side],
  required: ['side'],
);
const _shape = OneOfSchema(
  name: 'Shape',
  variants: [_circle, _square],
  discriminatorPropertyName: 'type',
);

const _point = ObjectSchema(name: 'Point', properties: [], required: []);
const _paged = ObjectSchema(name: 'Paged', properties: [], required: []);

const _id = SchemaProperty(
  specName: 'id',
  schema: PrimitiveSchema(primitiveType: 'string'),
  isRequired: true,
);
const _license = SchemaProperty(
  specName: 'license',
  schema: PrimitiveSchema(primitiveType: 'string'),
  isRequired: true,
);

const _customer = ObjectSchema(
  name: 'Customer',
  properties: [_id],
  required: ['id'],
);
const _driver = ObjectSchema(
  name: 'Driver',
  properties: [_id, _license],
  required: ['id', 'license'],
);

/// The spec from the bug report: Customer and Driver are branches of BOTH the
/// request and the response union of one endpoint, and Agency references
/// Customer the ordinary way.
final _reproDoc = _makeDoc(
  schemas: {
    'Agency': const ObjectSchema(
      name: 'Agency',
      properties: [
        _id,
        SchemaProperty(
          specName: 'customer',
          schema: _customer,
          isRequired: true,
        ),
      ],
      required: ['id', 'customer'],
    ),
    'Customer': _customer,
    'Driver': _driver,
    'RegisterRequest': const OneOfSchema(
      name: 'RegisterRequest',
      variants: [_customer, _driver],
    ),
    'RegisterResponse': const OneOfSchema(
      name: 'RegisterResponse',
      variants: [_customer, _driver],
    ),
  },
);

void main() {
  group('ModelGenerator — file header and alphabetical ordering', () {
    test('every emitted file starts with GENERATED CODE header', () {
      final doc = _makeDoc(
        schemas: {
          'User': const ObjectSchema(
            name: 'User',
            properties: [
              SchemaProperty(
                specName: 'id',
                schema: PrimitiveSchema(primitiveType: 'string'),
                isRequired: true,
              ),
            ],
            required: ['id'],
          ),
        },
      );
      final src = _source(doc, 'models/user.dart');
      expect(src, startsWith('// GENERATED CODE - DO NOT MODIFY BY HAND'));
      expect(src, contains('// Generated by dart_openapi_generator'));
    });

    test('properties emitted in alphabetical order', () {
      final doc = _makeDoc(
        schemas: {
          'Item': const ObjectSchema(
            name: 'Item',
            properties: [
              SchemaProperty(
                specName: 'zebra',
                schema: PrimitiveSchema(primitiveType: 'string'),
                isRequired: true,
              ),
              SchemaProperty(
                specName: 'apple',
                schema: PrimitiveSchema(primitiveType: 'string'),
                isRequired: true,
              ),
              SchemaProperty(
                specName: 'mango',
                schema: PrimitiveSchema(primitiveType: 'string'),
                isRequired: true,
              ),
            ],
            required: ['zebra', 'apple', 'mango'],
          ),
        },
      );
      final src = _source(doc, 'models/item.dart');
      final appleIdx = src.indexOf('apple');
      final mangoIdx = src.indexOf('mango');
      final zebraIdx = src.indexOf('zebra');
      expect(
        appleIdx,
        lessThan(mangoIdx),
        reason: 'apple must appear before mango',
      );
      expect(
        mangoIdx,
        lessThan(zebraIdx),
        reason: 'mango must appear before zebra',
      );
    });

    test(
      'schema names processed in alphabetical order — generate() keys sorted',
      () {
        final doc = _makeDoc(
          schemas: {
            'Zebra': const ObjectSchema(
              name: 'Zebra',
              properties: [],
              required: [],
            ),
            'Apple': const ObjectSchema(
              name: 'Apple',
              properties: [],
              required: [],
            ),
          },
        );
        final result = _makeGen(doc).generate(doc);
        expect(result.containsKey('models/zebra.dart'), isTrue);
        expect(result.containsKey('models/apple.dart'), isTrue);
      },
    );
  });

  group('ModelGenerator — object class structure', () {
    test(
      'type: object → final class with fromJson, toJson, copyWith, ==, hashCode',
      () {
        final doc = _makeDoc(
          schemas: {
            'User': const ObjectSchema(
              name: 'User',
              properties: [
                SchemaProperty(
                  specName: 'id',
                  schema: PrimitiveSchema(primitiveType: 'string'),
                  isRequired: true,
                ),
                SchemaProperty(
                  specName: 'email',
                  schema: PrimitiveSchema(primitiveType: 'string'),
                  isRequired: true,
                ),
              ],
              required: ['id', 'email'],
            ),
          },
        );
        final src = _source(doc, 'models/user.dart');
        expect(src, contains('final class User'));
        expect(
          src,
          contains('factory User.fromJson(Map<String, dynamic> json)'),
        );
        expect(src, contains('Map<String, dynamic> toJson()'));
        expect(src, contains('User copyWith('));
        expect(src, contains('bool operator =='));
        expect(src, contains('int get hashCode'));
      },
    );

    test('all-primitive object → const constructor', () {
      final doc = _makeDoc(
        schemas: {
          'Point': const ObjectSchema(
            name: 'Point',
            properties: [
              SchemaProperty(
                specName: 'x',
                schema: PrimitiveSchema(primitiveType: 'integer'),
                isRequired: true,
              ),
              SchemaProperty(
                specName: 'y',
                schema: PrimitiveSchema(primitiveType: 'integer'),
                isRequired: true,
              ),
            ],
            required: ['x', 'y'],
          ),
        },
      );
      final src = _source(doc, 'models/point.dart');
      expect(src, contains('const Point('));
    });

    test('object with List field → regular constructor (no const)', () {
      final doc = _makeDoc(
        schemas: {
          'Bag': const ObjectSchema(
            name: 'Bag',
            properties: [
              SchemaProperty(
                specName: 'items',
                schema: ArraySchema(
                  items: PrimitiveSchema(primitiveType: 'string'),
                ),
                isRequired: true,
              ),
            ],
            required: ['items'],
          ),
        },
      );
      final src = _source(doc, 'models/bag.dart');
      // Must NOT have const Bag( — List fields disqualify const
      expect(src, isNot(contains('const Bag(')));
      expect(src, contains('Bag('));
    });
  });

  group('ModelGenerator — deep equality', () {
    test('List field uses _deepEquals in == operator', () {
      final doc = _makeDoc(
        schemas: {
          'Tags': const ObjectSchema(
            name: 'Tags',
            properties: [
              SchemaProperty(
                specName: 'labels',
                schema: ArraySchema(
                  items: PrimitiveSchema(primitiveType: 'string'),
                ),
                isRequired: true,
              ),
            ],
            required: ['labels'],
          ),
        },
      );
      final src = _source(doc, 'models/tags.dart');
      expect(src, contains('_deepEquals'));
      expect(src, contains('int _deepHash'));
    });

    test('Map field uses _deepEquals in == operator', () {
      final doc = _makeDoc(
        schemas: {
          'Config': const ObjectSchema(
            name: 'Config',
            properties: [],
            required: [],
            additionalProperties: true,
          ),
        },
      );
      final src = _source(doc, 'models/config.dart');
      expect(src, contains('_deepEquals'));
      expect(src, contains('int _deepHash'));
    });
  });

  group('ModelGenerator — primitive type mapping', () {
    test('string → String, integer → int, number → double, boolean → bool', () {
      final doc = _makeDoc(
        schemas: {
          'Prim': const ObjectSchema(
            name: 'Prim',
            properties: [
              SchemaProperty(
                specName: 'a',
                schema: PrimitiveSchema(primitiveType: 'string'),
                isRequired: true,
              ),
              SchemaProperty(
                specName: 'b',
                schema: PrimitiveSchema(primitiveType: 'integer'),
                isRequired: true,
              ),
              SchemaProperty(
                specName: 'c',
                schema: PrimitiveSchema(primitiveType: 'number'),
                isRequired: true,
              ),
              SchemaProperty(
                specName: 'd',
                schema: PrimitiveSchema(primitiveType: 'boolean'),
                isRequired: true,
              ),
            ],
            required: ['a', 'b', 'c', 'd'],
          ),
        },
      );
      final src = _source(doc, 'models/prim.dart');
      expect(src, contains('final String a;'));
      expect(src, contains('final int b;'));
      expect(src, contains('final double c;'));
      expect(src, contains('final bool d;'));
    });

    test('array → List<T>', () {
      final doc = _makeDoc(
        schemas: {
          'Arr': const ObjectSchema(
            name: 'Arr',
            properties: [
              SchemaProperty(
                specName: 'items',
                schema: ArraySchema(
                  items: PrimitiveSchema(primitiveType: 'integer'),
                ),
                isRequired: true,
              ),
            ],
            required: ['items'],
          ),
        },
      );
      final src = _source(doc, 'models/arr.dart');
      expect(src, contains('final List<int> items;'));
    });
  });

  group('ModelGenerator — date-time handling', () {
    test('format: date-time → DateTime.parse (iso8601)', () {
      final doc = _makeDoc(
        schemas: {
          'Event': const ObjectSchema(
            name: 'Event',
            properties: [
              SchemaProperty(
                specName: 'created_at',
                schema: PrimitiveSchema(
                  primitiveType: 'string',
                  format: 'date-time',
                ),
                isRequired: true,
              ),
            ],
            required: ['created_at'],
          ),
        },
      );
      final src = _source(doc, 'models/event.dart');
      expect(src, contains('final DateTime createdAt;'));
      expect(src, contains('DateTime.parse('));
      expect(src, contains('toIso8601String()'));
    });
  });

  group('ModelGenerator — anonymous object → Map', () {
    test('anonymous inline ObjectSchema property → Map<String, dynamic>', () {
      final doc = _makeDoc(
        schemas: {
          'Wrapper': const ObjectSchema(
            name: 'Wrapper',
            properties: [
              SchemaProperty(
                specName: 'meta',
                schema: ObjectSchema(
                  // no name — anonymous
                  properties: [],
                  required: [],
                ),
                isRequired: true,
              ),
            ],
            required: ['meta'],
          ),
        },
      );
      final src = _source(doc, 'models/wrapper.dart');
      expect(src, contains('final Map<String, dynamic> meta;'));
    });
  });

  group('ModelGenerator — additionalProperties', () {
    test('inline union variants retain typed and free-form entries', () {
      final doc = _makeDoc(
        schemas: {
          'Choice': const OneOfSchema(
            name: 'Choice',
            variants: [
              ObjectSchema(
                properties: [
                  SchemaProperty(
                    specName: 'label',
                    schema: PrimitiveSchema(primitiveType: 'string'),
                    isRequired: true,
                  ),
                ],
                required: ['label'],
                additionalProperties: PrimitiveSchema(primitiveType: 'integer'),
              ),
              ObjectSchema(properties: [], required: []),
            ],
          ),
        },
      );
      final source = _source(doc, 'models/choice.dart');
      expect(source, contains('final String label;'));
      expect(
        'final Map<String, dynamic> additionalProperties;'.allMatches(source),
        hasLength(1),
      );
      expect(source, contains('final Map<String, int> additionalProperties;'));
    });

    test(
      'array typedefs keep anonymous map items compatible with responses',
      () {
        final doc = _makeDoc(
          schemas: {
            'Rows': const ArraySchema(
              name: 'Rows',
              items: ArraySchema(
                items: ObjectSchema(
                  isNullable: true,
                  properties: [],
                  required: [],
                  additionalProperties: ObjectSchema(
                    name: 'Market',
                    properties: [],
                    required: [],
                  ),
                ),
              ),
            ),
            'Market': const ObjectSchema(
              name: 'Market',
              properties: [],
              required: [],
            ),
          },
        );
        final source = _source(doc, 'models/rows.dart');
        expect(
          source,
          contains('typedef Rows = List<List<Map<String, dynamic>?>>;'),
        );
        expect(source, isNot(contains("import 'market.dart'")));
      },
    );

    // `.map<String, V>(...)` calls nested in place took the formatter seconds
    // per property: the conversion has to stay in a file-level helper.
    test('nested inline maps decode through the file-level helpers', () {
      final doc = _makeDoc(
        schemas: {
          'Limits': const ObjectSchema(
            name: 'Limits',
            properties: [
              SchemaProperty(
                specName: 'byName',
                schema: ObjectSchema(
                  properties: [],
                  required: [],
                  additionalProperties: ObjectSchema(
                    properties: [],
                    required: [],
                    additionalProperties: PrimitiveSchema(
                      primitiveType: 'integer',
                    ),
                  ),
                ),
                isRequired: false,
              ),
            ],
            required: [],
          ),
        },
      );
      final src = _source(doc, 'models/limits.dart');
      expect(src, contains('final Map<String, Map<String, int>>? byName;'));
      expect(src, contains('_mapFromJson<int>(v, (v) => _intFromJson(v))'));
      expect(src, isNot(contains('.map<String,')));
    });

    test('a scalar model with a colliding extras field stays const', () {
      final doc = _makeDoc(
        schemas: {
          'Config': const ObjectSchema(
            name: 'Config',
            properties: [
              SchemaProperty(
                specName: 'additionalProperties',
                schema: PrimitiveSchema(primitiveType: 'string'),
                isRequired: true,
              ),
            ],
            required: ['additionalProperties'],
            additionalProperties: PrimitiveSchema(primitiveType: 'string'),
          ),
        },
      );
      final src = _source(doc, 'models/config.dart');
      expect(src, contains('const Config('));
      expect(src, contains('this.additionalProperties2 = const {}'));
    });

    test(
      'additionalProperties: true → Map<String, dynamic> field named additionalProperties',
      () {
        final doc = _makeDoc(
          schemas: {
            'Config': const ObjectSchema(
              name: 'Config',
              properties: [
                SchemaProperty(
                  specName: 'name',
                  schema: PrimitiveSchema(primitiveType: 'string'),
                  isRequired: true,
                ),
                SchemaProperty(
                  specName: 'id',
                  schema: PrimitiveSchema(primitiveType: 'string'),
                  isReadOnly: true,
                  isRequired: true,
                ),
              ],
              required: ['name', 'id'],
              additionalProperties: true,
            ),
          },
        );
        final src = _source(doc, 'models/config.dart');
        expect(
          src,
          contains('final Map<String, dynamic> additionalProperties;'),
        );
        final output = src
            .split('toJson() =>')
            .last
            .replaceAll(RegExp(r'\s+'), '');
        expect(
          output,
          contains(
            "Map<String,dynamic>.of(additionalProperties)..removeWhere((k,_)=>const<String>{'id','name'}.contains(k))",
          ),
        );
        expect(src, contains('final String name;'));
      },
    );
  });

  group('ModelGenerator — enum', () {
    test(
      'enum: wire values preserved verbatim, Dart identifiers camelCased',
      () {
        final doc = _makeDoc(
          schemas: {
            'Status': const EnumSchema(
              name: 'Status',
              enumType: 'string',
              values: ['IN_PROGRESS', 'active', 'DONE'],
            ),
          },
        );
        final src = _source(doc, 'models/status.dart');
        // Dart identifiers must be camelCase
        expect(src, contains('inProgress'));
        expect(src, contains('active'));
        expect(src, contains('done'));
        // Wire values must be preserved verbatim in fromJson/toJson
        expect(src, contains("'IN_PROGRESS'"));
        expect(src, contains("'active'"));
        expect(src, contains("'DONE'"));
      },
    );

    test('enum values emitted in alphabetical order by Dart identifier', () {
      final doc = _makeDoc(
        schemas: {
          'Status': const EnumSchema(
            name: 'Status',
            enumType: 'string',
            values: ['DONE', 'ACTIVE', 'IN_PROGRESS'],
          ),
        },
      );
      final src = _source(doc, 'models/status.dart');
      // After camelCase: active, done, inProgress → alphabetical = active, done, inProgress
      final activeIdx = src.indexOf('active');
      final doneIdx = src.indexOf('done');
      final inProgressIdx = src.indexOf('inProgress');
      expect(activeIdx, lessThan(doneIdx));
      expect(doneIdx, lessThan(inProgressIdx));
    });

    test('digit-leading enum value gets enum prefix', () {
      final doc = _makeDoc(
        schemas: {
          'Speed': const EnumSchema(
            name: 'Speed',
            enumType: 'string',
            values: ['2fast', 'slow'],
          ),
        },
      );
      final src = _source(doc, 'models/speed.dart');
      expect(src, contains('enum2fast'));
      expect(src, contains("'2fast'")); // wire value preserved
    });
  });

  group('ModelGenerator — allOf flat merge', () {
    test(
      'allOf merges properties from all ObjectSchema members into one class',
      () {
        final doc = _makeDoc(
          schemas: {
            'Combined': const AllOfSchema(
              name: 'Combined',
              schemas: [
                ObjectSchema(
                  name: 'Base',
                  properties: [
                    SchemaProperty(
                      specName: 'id',
                      schema: PrimitiveSchema(primitiveType: 'string'),
                      isRequired: true,
                    ),
                  ],
                  required: ['id'],
                ),
                ObjectSchema(
                  name: 'Extended',
                  properties: [
                    SchemaProperty(
                      specName: 'name',
                      schema: PrimitiveSchema(primitiveType: 'string'),
                      isRequired: true,
                    ),
                  ],
                  required: ['name'],
                ),
              ],
            ),
          },
        );
        final src = _source(doc, 'models/combined.dart');
        expect(src, contains('final class Combined'));
        expect(src, contains('final String id;'));
        expect(src, contains('final String name;'));
        // Single class, no inheritance
        expect(src, isNot(contains('extends Base')));
      },
    );
  });

  group('ModelGenerator — readOnly / writeOnly', () {
    String user({bool allOf = false}) {
      const props = [
        SchemaProperty(
          specName: 'id',
          schema: PrimitiveSchema(primitiveType: 'string'),
          isRequired: true,
          isReadOnly: true,
        ),
        SchemaProperty(
          specName: 'password',
          schema: PrimitiveSchema(primitiveType: 'string'),
          isRequired: true,
          isWriteOnly: true,
        ),
        SchemaProperty(
          specName: 'email',
          schema: PrimitiveSchema(primitiveType: 'string'),
          isRequired: true,
        ),
      ];
      const object = ObjectSchema(
        name: 'User',
        properties: props,
        required: ['id', 'password', 'email'],
      );
      final doc = _makeDoc(
        schemas: {
          'User':
              allOf
                  ? const AllOfSchema(name: 'User', schemas: [object])
                  : object,
        },
      );
      return _source(doc, 'models/user.dart');
    }

    for (final allOf in [false, true]) {
      test('a readOnly property is optional and left out of toJson'
          '${allOf ? ' (allOf)' : ''}', () {
        final src = user(allOf: allOf);
        expect(src, contains('required this.email'));
        expect(src, isNot(contains('required this.id')));
        expect(src, contains('final String? id;'));
        expect(src, isNot(contains("'id':")));
      });

      test(
        'a required writeOnly property stays required to build, optional to decode'
        '${allOf ? ' (allOf)' : ''}',
        () {
          final src = user(allOf: allOf);
          // Required in the request direction, nullable for fromJson.
          expect(src, contains('required String this.password'));
          expect(src, contains('final String? password;'));
          expect(src, contains("json['password'] == null ? null"));
          expect(src, contains("'password': password"));
        },
      );

      test('a required readOnly property is still required by fromJson'
          '${allOf ? ' (allOf)' : ''}', () {
        final src = user(allOf: allOf);
        expect(src, contains("(throw ArgumentError.notNull('User.id'))"));
        // The field and the constructor argument stay optional.
        expect(src, contains('final String? id;'));
        expect(src, isNot(contains('required this.id')));
        // An absent writeOnly property stays allowed.
        expect(src, contains("json['password'] == null ? null"));
      });
    }

    test(
      'a required untyped property needs its key, an optional one does not',
      () {
        const object = ObjectSchema(
          name: 'Meta',
          properties: [
            SchemaProperty(
              specName: 'info',
              schema: AnySchema(),
              isRequired: true,
              isReadOnly: true,
            ),
            SchemaProperty(
              specName: 'value',
              schema: AnySchema(),
              isRequired: true,
            ),
            SchemaProperty(
              specName: 'secret',
              schema: AnySchema(),
              isRequired: true,
              isWriteOnly: true,
            ),
            SchemaProperty(
              specName: 'extra',
              schema: AnySchema(),
              isRequired: false,
            ),
          ],
          required: ['info', 'value', 'secret'],
        );
        final src = _source(
          _makeDoc(schemas: {'Meta': object}),
          'models/meta.dart',
        );
        for (final key in ['info', 'value']) {
          expect(src, contains("json.containsKey('$key')"));
          expect(src, contains("(throw ArgumentError.notNull('Meta.$key'))"));
        }
        expect(src, isNot(contains("json.containsKey('secret')")));
        expect(src, isNot(contains("json.containsKey('extra')")));
        expect(src, contains("secret: json['secret'],"));
        expect(src, contains("extra: json['extra'],"));
      },
    );
  });

  group('ModelGenerator — oneOf sealed class', () {
    test(r'discriminated oneOf reuses its $ref branches via implements', () {
      final doc = _makeDoc(
        schemas: {'Circle': _circle, 'Shape': _shape, 'Square': _square},
      );
      final src = _source(doc, 'models/shape.dart');

      expect(src, contains('sealed class Shape'));
      expect(src, contains('factory Shape.fromJson'));
      // The components stay components: they are declared once, in the
      // wrapper's library, and wired with implements — never re-declared as
      // private subtypes of the wrapper.
      expect(src, contains('final class Circle implements Shape'));
      expect(src, contains('final class Square implements Shape'));
      expect(src, isNot(contains('extends Shape')));
      expect(src, contains('throw ArgumentError'));
      expect(src, contains('final double radius;'));
      expect(src, contains('final double side;'));
    });

    test(
      'a component used by two unions is declared once, implementing both',
      () {
        // Regression: request and response of the same endpoint both listing the
        // same $ref branches used to emit Customer twice, in two files, with two
        // different supertypes — an ambiguous_export on the barrel.
        final files = _makeGen(_reproDoc).generate(_reproDoc);
        final all = files.values.join('\n');

        expect(
          RegExp(r'final class Customer\b').allMatches(all).length,
          1,
          reason: 'Customer must be declared exactly once across all files',
        );
        expect(
          all,
          contains(
            'final class Customer implements RegisterRequest, RegisterResponse',
          ),
        );
        expect(files.keys, contains('models/register_request.dart'));
        expect(
          files['models/register_request.dart'],
          contains('sealed class RegisterRequest'),
        );
        expect(
          files['models/register_request.dart'],
          contains('sealed class RegisterResponse'),
        );
      },
    );

    test(
      'a schema referencing a clustered component imports the cluster file',
      () {
        // Regression: agency.dart used to import customer.dart, a file the
        // generator never wrote.
        final files = _makeGen(_reproDoc).generate(_reproDoc);
        final agency = files['models/agency.dart']!;

        expect(agency, contains("import 'register_request.dart';"));
        expect(agency, isNot(contains("import 'customer.dart';")));
        expect(agency, contains('final Customer customer;'));
        expect(files.keys, isNot(contains('models/customer.dart')));
      },
    );

    test('a discriminated union sharing its branches types the switch', () {
      // Regression: Circle and Square implement both unions, so the arms of the
      // switch have no single common supertype and Dart infers `Object`.
      const polygon = OneOfSchema(
        name: 'Polygon',
        variants: [_circle, _square],
      );
      final doc = _makeDoc(
        schemas: {
          'Circle': _circle,
          'Polygon': polygon,
          'Shape': _shape,
          'Square': _square,
        },
      );
      final src = _source(doc, 'models/polygon.dart');

      expect(src, contains('final class Circle implements Polygon, Shape'));
      expect(src, contains('return switch (discriminator.toString()) {'));
      expect(src, contains('} as Shape;'));
    });

    test('a discriminated union that owns its branches keeps its switch', () {
      final doc = _makeDoc(
        schemas: {'Circle': _circle, 'Shape': _shape, 'Square': _square},
      );
      final src = _source(doc, 'models/shape.dart');

      expect(src, contains('return switch (discriminator.toString()) {'));
      expect(src, isNot(contains(' as Shape;')));
    });

    test('oneOf without discriminator decodes by trying the variants', () {
      final files = _makeGen(_reproDoc).generate(_reproDoc);
      final src = files['models/register_request.dart']!;

      expect(src, contains('return Customer.fromJson(json)'));
      expect(src, contains('return Driver.fromJson(json)'));
      expect(src, contains('catch (_) {}'));
      expect(src, contains("no variant matched the payload"));
      expect(src, isNot(contains('UnimplementedError')));
    });

    test('variants are tried most-specific first', () {
      // Customer{id} is a subset of Driver{id, license}: trying Customer first
      // would swallow every Driver payload.
      final src =
          _makeGen(
            _reproDoc,
          ).generate(_reproDoc)['models/register_request.dart']!;
      // The file also declares RegisterResponse.fromJson: scope the body to
      // the closing brace of the factory under test, or the ordering could be
      // asserted on the wrong one.
      final start = src.indexOf('factory RegisterRequest.fromJson');
      final end = src.indexOf('\n  }\n', start);
      expect(start, isNonNegative);
      expect(end, greaterThan(start));
      final body = src.substring(start, end);
      expect(
        body.indexOf('Driver.fromJson'),
        lessThan(body.indexOf('Customer.fromJson')),
      );
    });

    test(
      'a non-object branch becomes a value class and widens the signatures',
      () {
        final doc = _makeDoc(
          schemas: {
            'Point': _point,
            'Paged': _paged,
            'PointsResponse': const OneOfSchema(
              name: 'PointsResponse',
              variants: [
                ObjectSchema(name: 'Paged', properties: [], required: []),
                ArraySchema(
                  items: ObjectSchema(
                    name: 'Point',
                    properties: [],
                    required: [],
                  ),
                ),
              ],
            ),
          },
        );
        final src = _source(doc, 'models/points_response.dart');

        expect(src, contains('sealed class PointsResponse'));
        expect(src, contains('Object? toJson();'));
        expect(src, contains('factory PointsResponse.fromJson(Object? json)'));
        expect(
          src,
          contains(
            'final class PointsResponsePointList extends PointsResponse',
          ),
        );
        expect(src, contains('final List<Point> value;'));
        expect(src, contains('final class Paged implements PointsResponse'));
      },
    );

    test('an anonymous inline branch is still emitted as a subclass', () {
      final doc = _makeDoc(
        schemas: {
          'Thing': const OneOfSchema(
            name: 'Thing',
            variants: [
              ObjectSchema(
                properties: [
                  SchemaProperty(
                    specName: 'a',
                    schema: PrimitiveSchema(primitiveType: 'string'),
                    isRequired: true,
                  ),
                ],
                required: ['a'],
              ),
            ],
          ),
        },
      );
      final src = _source(doc, 'models/thing.dart');

      expect(src, contains('sealed class Thing'));
      expect(src, contains('final class ThingVariant0 extends Thing'));
      expect(src, contains('final String a;'));
    });
  });

  group('ModelGenerator — composite list items and map values', () {
    // Regression: items of a named oneOf/allOf were emitted as-is, so a
    // List<Shape> decoded with `.cast<Shape>()` — it compiles, then throws
    // `_Map<String, dynamic> is not a subtype of Shape` on element access.
    SpecDocument docWith(SchemaObject property) => _makeDoc(
      schemas: {
        'Circle': _circle,
        'Shape': _shape,
        'Square': _square,
        'Drawing': ObjectSchema(
          name: 'Drawing',
          properties: [
            SchemaProperty(
              specName: 'shapes',
              schema: property,
              isRequired: true,
            ),
          ],
          required: const ['shapes'],
        ),
      },
    );

    test('a list of a oneOf decodes each item with fromJson', () {
      final src = _source(
        docWith(const ArraySchema(items: _shape)),
        'models/drawing.dart',
      );

      expect(src, contains('final List<Shape> shapes;'));
      expect(
        src,
        contains('.map((e) => Shape.fromJson(e as Map<String, dynamic>))'),
      );
      expect(src, isNot(contains('.cast<Shape>()')));
    });

    test('a list of lists of a oneOf decodes the inner items', () {
      final src = _source(
        docWith(const ArraySchema(items: ArraySchema(items: _shape))),
        'models/drawing.dart',
      );

      expect(src, contains('Shape.fromJson(e as Map<String, dynamic>)'));
      expect(src, isNot(contains('.cast<Shape>()')));
    });

    test('a list of an allOf decodes each item with fromJson', () {
      const combined = AllOfSchema(name: 'Combined', schemas: [_circle]);
      final doc = _makeDoc(
        schemas: {
          'Circle': _circle,
          'Combined': combined,
          'Drawing': const ObjectSchema(
            name: 'Drawing',
            properties: [
              SchemaProperty(
                specName: 'items',
                schema: ArraySchema(items: combined),
                isRequired: true,
              ),
            ],
            required: ['items'],
          ),
        },
      );
      final src = _source(doc, 'models/drawing.dart');

      expect(src, contains('Combined.fromJson(e as Map<String, dynamic>)'));
      expect(src, isNot(contains('.cast<Combined>()')));
    });

    test('map values of a oneOf decode with fromJson', () {
      final doc = _makeDoc(
        schemas: {
          'Circle': _circle,
          'Shape': _shape,
          'Square': _square,
          'Layers': const ObjectSchema(
            name: 'Layers',
            properties: [],
            required: [],
            additionalProperties: _shape,
          ),
        },
      );
      final src = _source(doc, 'models/layers.dart');

      expect(src, contains('Shape.fromJson(v as Map<String, dynamic>)'));
    });

    test('items of a union with a non-object branch are passed uncast', () {
      // A polymorphic union's fromJson takes Object?: an item may be a list.
      const pointsResponse = OneOfSchema(
        name: 'PointsResponse',
        variants: [_paged, ArraySchema(items: _point)],
      );
      final doc = _makeDoc(
        schemas: {
          'Point': _point,
          'Paged': _paged,
          'PointsResponse': pointsResponse,
          'Pages': const ObjectSchema(
            name: 'Pages',
            properties: [
              SchemaProperty(
                specName: 'pages',
                schema: ArraySchema(items: pointsResponse),
                isRequired: true,
              ),
            ],
            required: ['pages'],
          ),
        },
      );
      final src = _source(doc, 'models/pages.dart');

      expect(src, contains('.map((e) => PointsResponse.fromJson(e))'));
    });

    SpecDocument docWithWrapper(String name, SchemaObject component) =>
        _makeDoc(
          schemas: {
            name: component,
            'Box': ObjectSchema(
              name: 'Box',
              properties: [
                SchemaProperty(
                  specName: 'items',
                  schema: ArraySchema(
                    items: AllOfSchema(name: name, schemas: [component]),
                  ),
                  isRequired: true,
                ),
              ],
              required: const ['items'],
            ),
          },
        );

    test('items of an allOf wrapping a primitive decode as the primitive', () {
      // `UserId` is a typedef for String: it has no fromJson to call.
      final src = _source(
        docWithWrapper(
          'UserId',
          const PrimitiveSchema(name: 'UserId', primitiveType: 'string'),
        ),
        'models/box.dart',
      );

      expect(src, contains('.map((e) => e as String)'));
      expect(src, isNot(contains('UserId.fromJson')));
    });

    test('items of an allOf wrapping a number enum go through num', () {
      // jsonDecode yields an int for `1`, which `as double` rejects.
      final src = _source(
        docWithWrapper(
          'Rating',
          const EnumSchema(
            name: 'Rating',
            enumType: 'number',
            values: [1, 2.5],
          ),
        ),
        'models/box.dart',
      );

      expect(src, contains('Rating.fromJson((e as num).toDouble())'));
    });

    test('an allOf around an inline primitive keeps its class', () {
      // `Inner` wraps an inline primitive, so its own name emits a class;
      // `Outer`, an alias of it, is a class too. The conversions must agree
      // with the emitted `Inner` type, not with the primitive it wraps.
      const inner = AllOfSchema(
        name: 'Inner',
        schemas: [PrimitiveSchema(primitiveType: 'string')],
      );
      const outer = AllOfSchema(name: 'Inner', schemas: [inner]);
      final doc = _makeDoc(
        schemas: {
          'Inner': inner,
          'Outer': outer,
          'Box': ObjectSchema(
            name: 'Box',
            properties: [
              SchemaProperty(
                specName: 'value',
                schema: outer,
                isRequired: true,
              ),
              SchemaProperty(
                specName: 'values',
                schema: ArraySchema(items: outer),
                isRequired: true,
              ),
            ],
            required: const ['value', 'values'],
          ),
          'Values': ObjectSchema(
            name: 'Values',
            properties: [],
            required: [],
            additionalProperties: outer,
          ),
        },
      );
      final src = _source(doc, 'models/box.dart');

      expect(src, contains('final Inner value;'));
      expect(src, contains('Inner.fromJson(json[\'value\']'));
      expect(
        src,
        contains('.map((e) => Inner.fromJson(e as Map<String, dynamic>))'),
      );
      expect(src, contains('value.toJson()'));
      expect(src, isNot(contains('as String')));

      final values = _source(doc, 'models/values.dart');

      expect(
        values,
        contains('final Map<String, Inner> additionalProperties;'),
      );
      expect(values, contains('Inner.fromJson(v as Map<String, dynamic>)'));
      expect(values, contains('MapEntry(k, v.toJson())'));
    });
  });

  group('ModelGenerator — nullable list items and map values', () {
    // anyOf: [{$ref: Circle}, {type: 'null'}] as an item, as the parser
    // builds it.
    const nullableCircle = AllOfSchema(
      name: 'Circle',
      schemas: [_circle],
      isNullable: true,
    );

    String sourceWith(SchemaProperty property) => _source(
      _makeDoc(
        schemas: {
          'Circle': _circle,
          'Holder': ObjectSchema(
            name: 'Holder',
            properties: [property],
            required: [property.specName],
          ),
        },
      ),
      'models/holder.dart',
    );

    test(
      'nullable model items are List<X?>, decoded and encoded null-safe',
      () {
        final src = sourceWith(
          const SchemaProperty(
            specName: 'circles',
            schema: ArraySchema(items: nullableCircle),
            isRequired: true,
          ),
        );
        expect(src, contains('final List<Circle?> circles;'));
        expect(
          src.replaceAll(RegExp(r'\s+'), ' '),
          contains(
            'e == null ? null : Circle.fromJson(e as Map<String, dynamic>)',
          ),
        );
        expect(src, contains('circles.map((e) => e?.toJson()).toList()'));
      },
    );

    test('nullable primitive items are List<T?>', () {
      final src = sourceWith(
        const SchemaProperty(
          specName: 'labels',
          schema: ArraySchema(
            items: PrimitiveSchema(primitiveType: 'string', isNullable: true),
          ),
          isRequired: true,
        ),
      );
      expect(src, contains('final List<String?> labels;'));
      expect(src, contains('e == null ? null : e as String'));
    });

    test('nullable additionalProperties values are Map<String, X?>', () {
      final src = _source(
        _makeDoc(
          schemas: {
            'Circle': _circle,
            'Rooms': const ObjectSchema(
              name: 'Rooms',
              properties: [
                SchemaProperty(
                  specName: 'home',
                  schema: PrimitiveSchema(primitiveType: 'string'),
                  isRequired: false,
                ),
              ],
              required: [],
              additionalProperties: nullableCircle,
            ),
          },
        ),
        'models/rooms.dart',
      );
      expect(src, contains('final Map<String, Circle?> additionalProperties;'));
      expect(
        src.replaceAll(RegExp(r'\s+'), ' '),
        contains(
          'v == null ? null : Circle.fromJson(v as Map<String, dynamic>)',
        ),
      );
      expect(src, contains('MapEntry(k, v?.toJson())'));
    });

    test('non-nullable items are unchanged', () {
      final src = sourceWith(
        const SchemaProperty(
          specName: 'circles',
          schema: ArraySchema(items: _circle),
          isRequired: true,
        ),
      );
      expect(src, contains('final List<Circle> circles;'));
      expect(src, contains('circles.map((e) => e.toJson()).toList()'));
      expect(src, isNot(contains('e == null')));
    });
  });

  group('ModelGenerator — wrapped union with a non-object branch', () {
    test('a nullable \$ref to it decodes the value uncast', () {
      const tag = OneOfSchema(
        name: 'Tag',
        isAnyOf: true,
        variants: [PrimitiveSchema(primitiveType: 'string'), _circle],
      );
      // anyOf: [{$ref: Tag}, {type: 'null'}], as the parser builds it.
      const nullableTag = AllOfSchema(
        name: 'Tag',
        schemas: [tag],
        isNullable: true,
      );
      final doc = _makeDoc(
        schemas: {
          'Circle': _circle,
          'Tag': tag,
          'Note': const ObjectSchema(
            name: 'Note',
            properties: [
              SchemaProperty(
                specName: 'tag',
                schema: nullableTag,
                isRequired: true,
              ),
            ],
            required: ['tag'],
          ),
        },
      );
      final src =
          _makeGen(doc)
              .generate(doc)
              .entries
              .firstWhere((e) => e.key.endsWith('note.dart'))
              .value;
      expect(src, contains("Tag.fromJson(json['tag'])"));
      expect(src, isNot(contains("Tag.fromJson(json['tag'] as Map")));
    });
  });

  group('ModelGenerator — integer | number as num', () {
    const numeric = PrimitiveSchema(primitiveType: numericPrimitiveType);

    test('a property is num and decodes without converting', () {
      final src = _source(
        _makeDoc(
          schemas: {
            'Reading': const ObjectSchema(
              name: 'Reading',
              properties: [
                SchemaProperty(
                  specName: 'value',
                  schema: numeric,
                  isRequired: true,
                ),
                SchemaProperty(
                  specName: 'samples',
                  schema: ArraySchema(items: numeric),
                  isRequired: true,
                ),
              ],
              required: ['value', 'samples'],
            ),
          },
        ),
        'models/reading.dart',
      );
      expect(src, contains('final num value;'));
      expect(src, contains("json['value'] as num"));
      expect(src, isNot(contains('toDouble()')));
      expect(src, contains('final List<num> samples;'));
      expect(src, contains('.map((e) => e as num)'));
    });

    test('an allOf around a num typedef is encoded as the number', () {
      const score = PrimitiveSchema(
        name: 'Score',
        primitiveType: numericPrimitiveType,
      );
      // What the parser makes of allOf: [{$ref: Score}] (and of a nullable
      // $ref to Score).
      const wrapped = AllOfSchema(name: 'Score', schemas: [score]);
      final src = _source(
        _makeDoc(
          schemas: {
            'Score': score,
            'Board': const ObjectSchema(
              name: 'Board',
              properties: [
                SchemaProperty(
                  specName: 'best',
                  schema: wrapped,
                  isRequired: true,
                ),
                SchemaProperty(
                  specName: 'all',
                  schema: ArraySchema(items: wrapped),
                  isRequired: true,
                ),
              ],
              required: ['best', 'all'],
            ),
          },
        ),
        'models/board.dart',
      );
      expect(src, contains("'best': best,"));
      expect(src, contains("'all': all,"));
      expect(src, isNot(contains('.toJson()')));
    });

    test('a named component is a typedef of num', () {
      final src = _source(
        _makeDoc(
          schemas: {
            'Score': const PrimitiveSchema(
              name: 'Score',
              primitiveType: numericPrimitiveType,
            ),
          },
        ),
        'models/score.dart',
      );
      expect(src, contains('typedef Score = num;'));
    });
  });

  group('ModelGenerator — model_class_modifier', () {
    SpecDocument mixedDoc() => _makeDoc(
      schemas: {
        'Point': _point,
        'Paged': _paged,
        'PointsResponse': const OneOfSchema(
          name: 'PointsResponse',
          variants: [
            ObjectSchema(name: 'Paged', properties: [], required: []),
            ArraySchema(
              items: ObjectSchema(name: 'Point', properties: [], required: []),
            ),
          ],
        ),
      },
    );

    test('defaults to `final class` — 0.3.0 output is unchanged', () {
      final src = _source(
        _makeDoc(schemas: {'Point': _point}),
        'models/point.dart',
      );
      expect(src, contains('final class Point'));
    });

    test('"none" drops the modifier on object classes', () {
      final src = _source(
        _makeDoc(schemas: {'Point': _point}),
        'models/point.dart',
        modelClassModifier: ModelClassModifier.none,
      );
      expect(src, matches(RegExp(r'^class Point\b', multiLine: true)));
      expect(src, isNot(contains('final class Point')));
    });

    test('"none" drops the modifier on oneOf variant arms too', () {
      final src = _source(
        mixedDoc(),
        'models/points_response.dart',
        modelClassModifier: ModelClassModifier.none,
      );
      expect(
        src,
        contains('class PointsResponsePointList extends PointsResponse'),
      );
      expect(src, isNot(contains('final class')));
    });

    test('the sealed oneOf wrapper stays sealed under "none"', () {
      final src = _source(
        mixedDoc(),
        'models/points_response.dart',
        modelClassModifier: ModelClassModifier.none,
      );
      expect(src, contains('sealed class PointsResponse'));
    });

    test('"none" changes the class modifier and nothing else', () {
      final doc = _makeDoc(
        schemas: {
          'Thing': const ObjectSchema(
            name: 'Thing',
            properties: [_id],
            required: ['id'],
          ),
        },
      );
      final src = _source(
        doc,
        'models/thing.dart',
        modelClassModifier: ModelClassModifier.none,
      );
      expect(src, isNot(contains('final class Thing')));
      expect(src, contains('final String id;'));
      expect(src, contains('Thing copyWith('));
      expect(src, contains('Map<String, dynamic> toJson()'));
      expect(src, contains('factory Thing.fromJson('));
    });
  });

  group('ModelGenerator — output invariants', () {
    test('every import in a model file resolves to an emitted file', () {
      // This is the invariant the oneOf bug broke: agency.dart imported a file
      // that was never written. Cheap to check, catches the whole class.
      final files = _makeGen(_reproDoc).generate(_reproDoc);
      final importPattern = RegExp(r"^import '([^:']+)';", multiLine: true);

      for (final entry in files.entries) {
        for (final match in importPattern.allMatches(entry.value)) {
          final target = 'models/${match.group(1)}';
          expect(
            files.keys,
            contains(target),
            reason:
                '${entry.key} imports ${match.group(1)}, which was never emitted',
          );
        }
      }
    });

    test('no class name is declared in two files', () {
      // Two declarations of the same name means ambiguous_export on the barrel.
      _declarationOwners(_makeGen(_reproDoc).generate(_reproDoc));
    });
  });

  group('ModelGenerator — nullable fields', () {
    test('absent-from-required → T? nullable, omitted in toJson if null', () {
      final doc = _makeDoc(
        schemas: {
          'Profile': const ObjectSchema(
            name: 'Profile',
            properties: [
              SchemaProperty(
                specName: 'id',
                schema: PrimitiveSchema(primitiveType: 'string'),
                isRequired: true,
              ),
              SchemaProperty(
                specName: 'bio',
                schema: PrimitiveSchema(primitiveType: 'string'),
                isRequired: false,
              ),
            ],
            required: ['id'],
          ),
        },
      );
      final src = _source(doc, 'models/profile.dart');
      expect(src, contains('final String id;'));
      expect(src, contains('final String? bio;'));
      // toJson must guard nullable field
      expect(src, contains('if (bio != null)'));
    });
  });

  group('ModelGenerator — copyWith sentinel', () {
    test(
      'copyWith uses _Undefined sentinel to allow clearing nullable fields',
      () {
        final doc = _makeDoc(
          schemas: {
            'Profile': const ObjectSchema(
              name: 'Profile',
              properties: [
                SchemaProperty(
                  specName: 'id',
                  schema: PrimitiveSchema(primitiveType: 'string'),
                  isRequired: true,
                ),
                SchemaProperty(
                  specName: 'bio',
                  schema: PrimitiveSchema(primitiveType: 'string'),
                  isRequired: false,
                ),
              ],
              required: ['id'],
            ),
          },
        );
        final src = _source(doc, 'models/profile.dart');
        expect(src, contains('class _Undefined'));
        expect(src, contains('const _Undefined _undefined'));
        expect(src, contains('Object? bio = _undefined'));
        expect(src, contains('identical(bio, _undefined)'));
      },
    );
  });

  group('ModelGenerator — anonymous array items (items: {})', () {
    test(
      'array property with anonymous items schema → toJson emits list directly, no .toJson()',
      () {
        final doc = _makeDoc(
          schemas: {
            'PageDto': const ObjectSchema(
              name: 'PageDto',
              properties: [
                SchemaProperty(
                  specName: 'data',
                  schema: ArraySchema(
                    items: ObjectSchema(
                      name: null,
                      properties: [],
                      required: [],
                    ),
                  ),
                  isRequired: false,
                ),
              ],
              required: [],
            ),
          },
        );
        final src = _source(doc, 'models/page_dto.dart');
        expect(src, isNot(contains('.toJson()')));
        expect(src, contains("if (data != null) 'data': data"));
      },
    );

    test(
      'array property with anonymous items schema → fromJson uses cast, not fromJson',
      () {
        final doc = _makeDoc(
          schemas: {
            'PageDto': const ObjectSchema(
              name: 'PageDto',
              properties: [
                SchemaProperty(
                  specName: 'data',
                  schema: ArraySchema(
                    items: ObjectSchema(
                      name: null,
                      properties: [],
                      required: [],
                    ),
                  ),
                  isRequired: false,
                ),
              ],
              required: [],
            ),
          },
        );
        final src = _source(doc, 'models/page_dto.dart');
        expect(src, contains('.cast<Map<String, dynamic>>()'));
      },
    );
  });

  group('ModelGenerator — hashCode with >20 fields', () {
    SchemaProperty strProp(String name) => SchemaProperty(
      specName: name,
      schema: const PrimitiveSchema(primitiveType: 'string'),
      isRequired: true,
    );

    test(
      'class with 21 string fields → hashCode uses Object.hashAll, not Object.hash',
      () {
        final props = List.generate(21, (i) => strProp('field$i'));
        final doc = _makeDoc(
          schemas: {
            'BigDto': ObjectSchema(
              name: 'BigDto',
              properties: props,
              required: props.map((p) => p.specName).toList(),
            ),
          },
        );
        final src = _source(doc, 'models/big_dto.dart');
        expect(src, contains('Object.hashAll(['));
        expect(src, isNot(matches(RegExp(r'Object\.hash\([^)]{200,}'))));
      },
    );

    test(
      'class with 20 string fields → hashCode uses Object.hash (not Object.hashAll)',
      () {
        final props = List.generate(20, (i) => strProp('field$i'));
        final doc = _makeDoc(
          schemas: {
            'MedDto': ObjectSchema(
              name: 'MedDto',
              properties: props,
              required: props.map((p) => p.specName).toList(),
            ),
          },
        );
        final src = _source(doc, 'models/med_dto.dart');
        expect(src, contains('Object.hash('));
      },
    );
  });

  group('ModelGenerator — oneOf branch classification', () {
    test(
      'a synthesised value class yields to a real component of the same name',
      () {
        // FooString is a component the user owns; the value holder for the
        // string branch of Foo would be called FooString too. Declaring the
        // name twice is exactly the ambiguous_export the clustering fixes.
        final doc = _makeDoc(
          schemas: {
            'FooString': const ObjectSchema(
              name: 'FooString',
              properties: [_id],
              required: ['id'],
            ),
            'Foo': const OneOfSchema(
              name: 'Foo',
              variants: [PrimitiveSchema(primitiveType: 'string')],
            ),
          },
        );

        final owner = _declarationOwners(_makeGen(doc).generate(doc));
        // The user's component keeps its name; the synthesised one gives way.
        expect(owner['FooString'], 'models/foo_string.dart');
        expect(owner['FooString2'], 'models/foo.dart');
      },
    );

    test(r'an unresolvable $ref branch warns instead of crashing', () {
      // A $ref that resolved outside #/components/schemas: named and
      // class-shaped, but there is no component to reuse.
      final doc = _makeDoc(
        schemas: {
          'Thing': const OneOfSchema(
            name: 'Thing',
            variants: [
              ObjectSchema(name: 'Elsewhere', properties: [], required: []),
              ObjectSchema(name: 'Point', properties: [], required: []),
            ],
          ),
          'Point': _point,
        },
      );
      final warnings = <String>[];
      final registry = buildNameRegistry(doc);
      final files = ModelGenerator(
        registry,
        ModelLayout.build(doc, registry),
        DateTimeConverter.iso8601,
        onWarning: warnings.add,
      ).generate(doc);

      expect(warnings, isNotEmpty);
      expect(warnings.join('\n'), contains('Elsewhere'));
      final src = files['models/thing.dart']!;
      expect(src, contains('sealed class Thing'));
      // The resolvable branch is still wired up; the missing one is dropped.
      expect(src, contains('Point.fromJson'));
      expect(src, isNot(contains('Elsewhere')));
    });

    test(r'a nested oneOf $ref branch joins the same cluster', () {
      final doc = _makeDoc(
        schemas: {
          'Leaf': const ObjectSchema(
            name: 'Leaf',
            properties: [_id],
            required: ['id'],
          ),
          'Inner': const OneOfSchema(
            name: 'Inner',
            variants: [
              ObjectSchema(name: 'Leaf', properties: [_id], required: ['id']),
            ],
          ),
          'Outer': const OneOfSchema(
            name: 'Outer',
            variants: [
              OneOfSchema(
                name: 'Inner',
                variants: [
                  ObjectSchema(
                    name: 'Leaf',
                    properties: [_id],
                    required: ['id'],
                  ),
                ],
              ),
            ],
          ),
        },
      );
      final files = _makeGen(doc).generate(doc);

      expect(files.keys, ['models/inner.dart']);
      final src = files['models/inner.dart']!;
      expect(src, contains('sealed class Inner implements Outer'));
      expect(src, contains('sealed class Outer'));
      expect(src, contains('final class Leaf implements Inner'));
    });
  });

  group('ModelGenerator — lenient oneOf (Unknown<Name> variant)', () {
    final doc = _makeDoc(
      schemas: {'Circle': _circle, 'Shape': _shape, 'Square': _square},
    );

    test('a strict union has no Unknown variant and still throws', () {
      final src = _source(doc, 'models/shape.dart');

      expect(src, isNot(contains('UnknownShape')));
      expect(src, isNot(contains('_deepEquals')));
      expect(src, contains('Unknown Shape discriminator value'));
    });

    test('a lenient union falls back to UnknownShape', () {
      final src = _source(doc, 'models/shape.dart', lenientWrappers: {'Shape'});

      expect(src, contains('_ => UnknownShape(json),'));
      expect(src, isNot(contains('Unknown Shape discriminator value')));
      expect(src, contains('final class UnknownShape implements Shape {'));
      expect(src, contains('const UnknownShape(this.json);'));
      expect(src, contains('final Map<String, dynamic> json;'));
      expect(src, contains('Map<String, dynamic> toJson() => json;'));
      expect(src, contains('_deepEquals(json, other.json)'));
      expect(src, contains('int get hashCode => _deepHash(json);'));
    });

    test('a missing or null discriminator still throws', () {
      final src = _source(doc, 'models/shape.dart', lenientWrappers: {'Shape'});

      // The guard precedes the switch, so the fallback never sees it.
      expect(
        src.indexOf('Missing or null discriminator "type"'),
        lessThan(src.indexOf('_ => UnknownShape(json)')),
      );
      expect(
        src,
        contains(
          "throw ArgumentError('Missing or null discriminator \"type\" in JSON')",
        ),
      );
    });

    test('only the listed union is lenient', () {
      final pets = _makeDoc(
        schemas: {
          'Circle': _circle,
          'Shape': _shape,
          'Square': _square,
          'Pet': const OneOfSchema(
            name: 'Pet',
            variants: [
              ObjectSchema(name: 'Cat', properties: [_id], required: ['id']),
            ],
            discriminatorPropertyName: 'species',
          ),
        },
      );
      final files = _makeGen(pets, lenientWrappers: {'Shape'}).generate(pets);

      expect(files['models/shape.dart'], contains('class UnknownShape'));
      expect(files['models/pet.dart'], isNot(contains('UnknownPet')));
      expect(
        files['models/pet.dart'],
        contains('Unknown Pet discriminator value'),
      );
    });

    test('a union without a discriminator is left alone', () {
      final doc = _makeDoc(
        schemas: {
          'Circle': _circle,
          'Square': _square,
          'Shape': const OneOfSchema(
            name: 'Shape',
            variants: [_circle, _square],
          ),
        },
      );
      final src = _source(doc, 'models/shape.dart', lenientWrappers: {'Shape'});

      expect(src, isNot(contains('UnknownShape')));
      expect(src, contains('no variant matched the payload'));
    });

    test('model_class_modifier none drops the final modifier', () {
      final src = _source(
        doc,
        'models/shape.dart',
        modelClassModifier: ModelClassModifier.none,
        lenientWrappers: {'Shape'},
      );

      expect(src, contains('class UnknownShape implements Shape {'));
      expect(src, isNot(contains('final class UnknownShape')));
    });

    test('a polymorphic union returns Object? from toJson', () {
      final mixed = _makeDoc(
        schemas: {
          'Circle': _circle,
          'Shape': const OneOfSchema(
            name: 'Shape',
            variants: [_circle, PrimitiveSchema(primitiveType: 'string')],
            discriminatorPropertyName: 'type',
          ),
        },
      );
      final src = _source(
        mixed,
        'models/shape.dart',
        lenientWrappers: {'Shape'},
      );

      expect(src, contains('Object? toJson() => json;'));
      expect(src, contains('_ => UnknownShape(json),'));
    });

    test('the name yields to a component already called UnknownShape', () {
      final taken = _makeDoc(
        schemas: {
          'Circle': _circle,
          'Shape': _shape,
          'Square': _square,
          'UnknownShape': const ObjectSchema(
            name: 'UnknownShape',
            properties: [_id],
            required: ['id'],
          ),
        },
      );
      final files = _makeGen(taken, lenientWrappers: {'Shape'}).generate(taken);

      expect(
        files['models/shape.dart'],
        allOf(
          contains('_ => UnknownShape2(json),'),
          contains('final class UnknownShape2 implements Shape'),
        ),
      );
      expect(
        files['models/unknown_shape.dart'],
        contains('final class UnknownShape {'),
      );
      _declarationOwners(files);
    });

    test('turning lenient on renames no class that already exists', () {
      final inline = _makeDoc(
        schemas: {
          'Shape': const OneOfSchema(
            name: 'Shape',
            variants: [
              ObjectSchema(properties: [_side], required: ['side']),
              ObjectSchema(properties: [_radius], required: ['radius']),
            ],
            discriminatorPropertyName: 'type',
          ),
          'UnknownShape': _square,
        },
      );
      final strict = _declarationOwners(_makeGen(inline).generate(inline));
      final lenient = _declarationOwners(
        _makeGen(inline, lenientWrappers: {'Shape'}).generate(inline),
      );

      expect(lenient.keys.toSet(), {...strict.keys, 'UnknownShape2'});
    });
  });

  group('ModelGenerator — lenient oneOf configured through build.yaml', () {
    const lenient = UnknownDiscriminator.lenient;

    Future<String> market({
      UnknownDiscriminator mode = UnknownDiscriminator.strict,
      List<String> unions = const [],
    }) async {
      final r = await generateFixture(
        'lenient_union.yaml',
        unknownDiscriminator: mode,
        lenientUnions: unions,
      );
      return r.files['models/market.dart']!;
    }

    Future<String> pet({
      UnknownDiscriminator mode = UnknownDiscriminator.strict,
      List<String> unions = const [],
    }) async {
      final r = await generateFixture(
        'lenient_union.yaml',
        unknownDiscriminator: mode,
        lenientUnions: unions,
      );
      return r.files['models/pet.dart']!;
    }

    test('strict is the default: no Unknown variant anywhere', () async {
      final r = await generateFixture('lenient_union.yaml');
      final all = r.files.values.join('\n');

      expect(all, isNot(contains(RegExp('Unknown[A-Z]'))));
      expect(all, contains('Unknown Market discriminator value'));
      expect(all, contains('Unknown Pet discriminator value'));
    });

    test('lenient globally: every discriminated union gets one', () async {
      expect(await market(mode: lenient), contains('_ => UnknownMarket(json)'));
      expect(await pet(mode: lenient), contains('_ => UnknownPet(json)'));
    });

    test(
      'lenient globally leaves a union with no discriminator alone',
      () async {
        final r = await generateFixture(
          'lenient_union.yaml',
          unknownDiscriminator: lenient,
        );
        final src = r.files['models/plain.dart']!;

        expect(src, isNot(contains('UnknownPlain')));
        expect(src, contains('no variant matched the payload'));
      },
    );

    test('strict + lenient_unions: only the listed union is lenient', () async {
      final listed = await market(unions: ['Market']);
      final other = await pet(unions: ['Market']);

      expect(listed, contains('_ => UnknownMarket(json)'));
      expect(other, isNot(contains('UnknownPet')));
      expect(other, contains('Unknown Pet discriminator value'));
    });

    test('a listed union is validated even under a global lenient', () {
      expect(
        generateFixture(
          'lenient_union.yaml',
          unknownDiscriminator: lenient,
          lenientUnions: ['Nope'],
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('the Unknown variant yields to a generated service name', () async {
      final strict = await generateFixture('lenient_union_name_clash.yaml');
      final lenientResult = await generateFixture(
        'lenient_union_name_clash.yaml',
        unknownDiscriminator: lenient,
      );

      // Strict is untouched: the union has no Unknown variant at all.
      expect(strict.files['models/api.dart'], isNot(contains('UnknownApi')));
      // The tag `unknown` already generates the service UnknownApi.
      expect(
        lenientResult.files['services/unknown_api.dart'],
        contains('class UnknownApi'),
      );
      expect(
        lenientResult.files['models/api.dart'],
        allOf(
          contains('_ => UnknownApi2(json),'),
          contains('final class UnknownApi2 implements Api'),
        ),
      );
      // Every public name is declared once, or the barrel is ambiguous.
      _declarationOwners(lenientResult.files);
    });

    test('the Unknown variant yields to the client name', () async {
      final r = await generateFixture(
        'lenient_union_name_clash.yaml',
        clientName: 'UnknownApi2',
        unknownDiscriminator: lenient,
      );

      // UnknownApi is the service, UnknownApi2 the client: the next is free.
      expect(
        r.files['models/api.dart'],
        contains('final class UnknownApi3 implements Api'),
      );
      _declarationOwners(r.files);
    });

    test('a name that is not a schema fails the build, naming it', () {
      expect(
        generateFixture('lenient_union.yaml', lenientUnions: ['Marekt']),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('"Marekt"'),
              contains('lenient_unions'),
              contains('not a schema of the spec'),
              // The way out: the unions it could have meant.
              contains('Eligible unions: Market, Pet'),
            ),
          ),
        ),
      );
    });

    test('a schema that is not a oneOf fails the build, naming it', () {
      expect(
        generateFixture('lenient_union.yaml', lenientUnions: ['Football']),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('"Football"'),
              contains('not a oneOf or anyOf with a discriminator'),
            ),
          ),
        ),
      );
    });

    test('a oneOf without a discriminator fails the build, naming it', () {
      expect(
        generateFixture('lenient_union.yaml', lenientUnions: ['Plain']),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('"Plain"'),
              contains('is a oneOf without a discriminator'),
            ),
          ),
        ),
      );
    });
  });

  group('property constraints', () {
    String source(List<SchemaProperty> props) => _source(
      _makeDoc(
        schemas: {
          'Widget': ObjectSchema(
            name: 'Widget',
            properties: props,
            required: const [],
          ),
        },
      ),
      'models/widget.dart',
    );

    test('are rendered as a doc comment on the field', () {
      final out = source(const [
        SchemaProperty(
          specName: 'score',
          schema: PrimitiveSchema(primitiveType: 'integer'),
          isRequired: false,
          constraints: {'minimum': 0, 'maximum': 100, 'multipleOf': 5},
        ),
      ]);
      expect(
        out,
        contains(
          '  /// Constraints: minimum 0, maximum 100, multiple of 5.\n'
          '  final int? score;',
        ),
      );
    });

    test('read naturally for every keyword', () {
      final out = source(const [
        SchemaProperty(
          specName: 'a',
          schema: PrimitiveSchema(primitiveType: 'number'),
          isRequired: false,
          constraints: {'minimum': 0, 'exclusiveMinimum': true},
        ),
        SchemaProperty(
          specName: 'b',
          schema: PrimitiveSchema(primitiveType: 'number'),
          isRequired: false,
          constraints: {'exclusiveMaximum': 10},
        ),
        SchemaProperty(
          specName: 'c',
          schema: PrimitiveSchema(primitiveType: 'string'),
          isRequired: false,
          constraints: {'minLength': 2, 'maxLength': 8, 'pattern': r'^[a-z]+$'},
        ),
        SchemaProperty(
          specName: 'd',
          schema: ArraySchema(items: PrimitiveSchema(primitiveType: 'string')),
          isRequired: false,
          constraints: {'minItems': 1, 'maxItems': 3, 'uniqueItems': true},
        ),
        SchemaProperty(
          specName: 'e',
          schema: ObjectSchema(properties: [], required: []),
          isRequired: false,
          constraints: {'minProperties': 1, 'maxProperties': 4},
        ),
      ]);
      expect(out, contains('/// Constraints: exclusive minimum 0.'));
      expect(out, contains('/// Constraints: exclusive maximum 10.'));
      expect(
        out,
        contains(
          r'/// Constraints: minimum length 2, maximum length 8, '
          r'pattern `^[a-z]+$`.',
        ),
      );
      expect(
        out,
        contains(
          '/// Constraints: minimum items 1, maximum items 3, unique items.',
        ),
      );
      expect(
        out,
        contains(
          '/// Constraints: minimum properties 1, maximum properties 4.',
        ),
      );
    });

    test('a keyword that does not constrain is left out', () {
      final out = source(const [
        SchemaProperty(
          specName: 'tags',
          schema: ArraySchema(items: PrimitiveSchema(primitiveType: 'string')),
          isRequired: false,
          constraints: {'uniqueItems': false},
        ),
      ]);
      expect(out, isNot(contains('Constraints')));
    });

    test(
      'reach the generated fields of a parsed spec, merged allOf included',
      () async {
        final r = await generateFixture('constraints.yaml');
        final out =
            r.files.entries
                .singleWhere((e) => e.key.endsWith('profile.dart'))
                .value;
        expect(out, contains('/// Constraints: pattern `^[a-z0-9-]+\$`.'));
        expect(
          out,
          contains('/// Constraints: minimum 0, exclusive maximum 100.'),
        );
        expect(
          out,
          contains('/// Constraints: minimum items 1, unique items.'),
        );
        expect(
          out,
          contains('/// Constraints: minimum length 2, maximum length 8.'),
        );
        // A line terminator inside a pattern stays inside the doc comment.
        expect(out, contains(r'/// Constraints: pattern `^a\nb$`.'));
        final node =
            r.files.entries
                .singleWhere((e) => e.key.endsWith('node.dart'))
                .value;
        // A recursive property keeps its constraints too.
        expect(node, contains('/// Constraints: maximum properties 3.'));
      },
    );

    test('a field without constraints has no doc comment', () {
      final out = source(const [
        SchemaProperty(
          specName: 'name',
          schema: PrimitiveSchema(primitiveType: 'string'),
          isRequired: false,
        ),
      ]);
      expect(out, isNot(contains('Constraints')));
    });
  });

  test('a required back-reference is written as null only when its target '
      'takes null', () {
    String node({required bool isNullable, String target = 'Node'}) => _source(
      _makeDoc(
        schemas: {
          'Alias': AllOfSchema(
            name: 'Alias',
            schemas: [createCyclicRef('/components/schemas/Node')],
          ),
          'Node': ObjectSchema(
            name: 'Node',
            isNullable: isNullable,
            required: const ['next'],
            properties: [
              SchemaProperty(
                specName: 'next',
                schema: createCyclicRef('/components/schemas/$target'),
                isRequired: true,
              ),
            ],
          ),
        },
      ),
      'models/node.dart',
    );

    final strict = node(isNullable: false);
    expect(strict, contains('Node({this.next})'));
    expect(strict, contains("if (next != null) 'next': next!.toJson()"));

    final nullable = node(isNullable: true);
    expect(nullable, contains('Node({required this.next})'));
    expect(nullable, contains("'next': next == null ? null : next!.toJson()"));

    final alias = node(isNullable: true, target: 'Alias');
    expect(alias, contains('Node({required this.next})'));
    expect(alias, contains("'next': next == null ? null : next!.toJson()"));
  });
}

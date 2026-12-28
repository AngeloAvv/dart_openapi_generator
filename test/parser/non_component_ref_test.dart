import 'package:dart_openapi_generator/src/model/openapi_parse_exception.dart';
import 'package:dart_openapi_generator/src/model/schema_object.dart';
import 'package:dart_openapi_generator/src/model/spec_document.dart';
import 'package:dart_openapi_generator/src/parser/openapi_parser.dart';
import 'package:dart_openapi_generator/src/parser/source_map.dart';
import 'package:test/test.dart';

SpecDocument _parse(
  Map<String, dynamic> schemas, {
  Map<String, dynamic> extra = const {},
}) => const OpenApiParser().parse({
  'openapi': '3.1.0',
  'info': {'title': 'Test', 'version': '1.0.0'},
  'paths': <String, dynamic>{},
  'components': {'schemas': schemas},
  ...extra,
}, const SourceMap({}));

SpecDocument _parseSpec(
  Map<String, dynamic> schemas,
  Map<String, dynamic> paths,
) => const OpenApiParser().parse({
  'openapi': '3.1.0',
  'info': {'title': 'Test', 'version': '1.0.0'},
  'paths': paths,
  'components': {'schemas': schemas},
}, const SourceMap({}));

Map<String, dynamic> _ref(String pointer) => {r'$ref': pointer};

void main() {
  test(
    'a parameter and a reference with the same base keep separate enums',
    () {
      final target = _ref(r'#/components/schemas/Search/$defs/FilterParameter');
      Map<String, dynamic> modes(List<String> values) => {
        'mode': {'type': 'string', 'enum': values},
      };
      final doc = _parseSpec(
        {
          'Search': {
            'type': 'object',
            r'$defs': {
              'FilterParameter': {
                'type': 'object',
                'properties': modes(['fast', 'slow']),
              },
            },
          },
        },
        {
          '/search': {
            'get': {
              'operationId': 'search',
              'parameters': [
                {
                  'name': 'filter',
                  'in': 'query',
                  'schema': {
                    'properties': modes(['fast']),
                    'allOf': [
                      target,
                      {'type': 'object'},
                    ],
                  },
                },
                {'name': 'other', 'in': 'query', 'schema': target},
              ],
            },
          },
        },
      );
      final params = doc.operations.single.parameters;
      final merged = params.first.schema as AllOfSchema;
      final referenced = params.last.schema as ObjectSchema;
      EnumSchema mode(ObjectSchema schema) =>
          schema.properties.single.schema as EnumSchema;
      expect(referenced.name, 'SearchFilterParameter');
      expect(merged.name, 'SearchFilterParameter2');
      expect(mode(referenced).values, ['fast', 'slow']);
      expect(mode(merged.schemas.first as ObjectSchema).values, ['fast']);
    },
  );

  for (final overridden in [true, false]) {
    test('a later response keeps its name when a path parameter is '
        '${overridden ? "overridden" : "shared"}', () {
      const filter = {'name': 'filter', 'in': 'query'};
      final doc = _parseSpec(
        {
          'Order': {
            'type': 'object',
            r'$defs': {
              'FilterParameter': {
                'type': 'object',
                'properties': {
                  'id': {'type': 'string'},
                },
              },
            },
          },
        },
        {
          '/order': {
            'parameters': [
              {
                ...filter,
                'schema': {
                  'allOf': [
                    {'type': 'object'},
                    {'type': 'object'},
                  ],
                  'properties': {
                    'mode': {
                      'type': 'string',
                      'enum': ['fast', 'slow'],
                    },
                  },
                },
              },
            ],
            for (final method in ['get', 'post'])
              method: {
                if (overridden)
                  'parameters': [
                    {
                      ...filter,
                      'schema': {'type': 'string'},
                    },
                  ],
                'responses': {
                  '204': {'description': 'ok'},
                },
              },
          },
          '/later': {
            'get': {
              'responses': {
                '200': {
                  'description': 'ok',
                  'content': {
                    'application/json': {
                      'schema': _ref(
                        r'#/components/schemas/Order/$defs/FilterParameter',
                      ),
                    },
                  },
                },
              },
            },
          },
        },
      );
      expect(
        doc.operations.last.responses['200']!.schema!.name,
        'OrderFilterParameter',
      );
      expect(
        doc.schemas.keys,
        unorderedEquals([
          'Order',
          'OrderFilterParameter',
          if (!overridden) 'OrderFilterParameter2',
          if (!overridden) 'OrderFilterParameter2Mode',
        ]),
      );
      for (final op in doc.operations.take(2)) {
        expect(
          op.parameters.single.schema.name,
          overridden ? null : 'OrderFilterParameter2',
        );
      }
    });
  }

  group(r'$ref to a non-component pointer', () {
    final order = {
      'type': 'object',
      'properties': {
        'address': _ref('#/components/schemas/Order/\$defs/Address'),
      },
      r'$defs': {
        'Address': {
          'type': 'object',
          'properties': {
            'street': {'type': 'string'},
          },
        },
      },
    };

    test(r'a $defs target is registered under a name from its pointer', () {
      final doc = _parse({'Order': order});
      expect(doc.schemas.keys, containsAll(['Order', 'OrderAddress']));
      final address = doc.schemas['OrderAddress'];
      expect(address, isA<ObjectSchema>());
      expect(address!.name, 'OrderAddress');
      final property =
          (doc.schemas['Order']! as ObjectSchema).properties.single;
      expect(property.schema.name, 'OrderAddress');
    });

    test('several refs to the same pointer share one schema', () {
      final doc = _parse({
        'Order': {
          ...order,
          'properties': {
            'billing': _ref('#/components/schemas/Order/\$defs/Address'),
            'shipping': _ref('#/components/schemas/Order/\$defs/Address'),
          },
        },
      });
      final props = (doc.schemas['Order']! as ObjectSchema).properties;
      expect(identical(props[0].schema, props[1].schema), isTrue);
      expect(
        doc.schemas.keys.where((k) => k.startsWith('Order')),
        hasLength(2),
      );
    });

    test('a name that collides with a component is disambiguated', () {
      final doc = _parse({
        'Order': order,
        'OrderAddress': {'type': 'object', 'properties': {}},
      });
      expect(
        doc.schemas.keys,
        containsAll(['Order', 'OrderAddress', 'OrderAddress2']),
      );
      final property =
          (doc.schemas['Order']! as ObjectSchema).properties.single;
      expect(property.schema.name, 'OrderAddress2');
    });

    test('a pointer into a nested property is named after its path', () {
      final doc = _parse({
        'Order': {
          'type': 'object',
          'properties': {
            'billing': {
              'type': 'object',
              'properties': {
                'zip': {'type': 'string'},
              },
            },
            'shipping': _ref('#/components/schemas/Order/properties/billing'),
          },
        },
      });
      final shipping =
          (doc.schemas['Order']! as ObjectSchema).properties.last.schema;
      expect(shipping.name, 'OrderBilling');
      expect(doc.schemas['OrderBilling'], isA<ObjectSchema>());
    });

    test(r'a $defs schema that refers to itself is recursive, not a crash', () {
      final doc = _parse({
        'Tree': {
          'type': 'object',
          'properties': {'root': _ref('#/components/schemas/Tree/\$defs/Node')},
          r'$defs': {
            'Node': {
              'type': 'object',
              'properties': {
                'next': _ref('#/components/schemas/Tree/\$defs/Node'),
              },
            },
          },
        },
      });
      final node = doc.schemas['TreeNode']! as ObjectSchema;
      expect(cyclicRefTargetName(node.properties.single.schema), 'TreeNode');
    });

    test('an unresolvable pointer fails with a parse error naming it', () {
      expect(
        () => _parse({
          'Order': {
            'type': 'object',
            'properties': {
              'address': _ref('#/components/schemas/Order/\$defs/Missing'),
            },
          },
        }),
        throwsA(
          isA<OpenApiParseException>().having(
            (e) => e.message,
            'message',
            contains('#/components/schemas/Order/\$defs/Missing'),
          ),
        ),
      );
    });

    test('a name taken by an inline response model is not reused', () {
      final doc = _parseSpec(
        {
          'Order': {
            'type': 'object',
            'properties': {
              'reply': _ref('#/components/schemas/Order/\$defs/Response'),
            },
            r'$defs': {
              'Response': {
                'type': 'object',
                'properties': {
                  'code': {'type': 'integer'},
                },
              },
            },
          },
        },
        {
          '/order': {
            'get': {
              'operationId': 'order',
              'responses': {
                '200': {
                  'description': 'ok',
                  'content': {
                    'application/json': {
                      'schema': {
                        'type': 'object',
                        'properties': {
                          'id': {'type': 'string'},
                        },
                      },
                    },
                  },
                },
              },
            },
          },
        },
      );
      final inline = doc.schemas['OrderResponse']! as ObjectSchema;
      expect(inline.properties.single.specName, 'id');
      final reply = (doc.schemas['Order']! as ObjectSchema).properties.single;
      expect(reply.schema.name, 'OrderResponse2');
      final target = doc.schemas['OrderResponse2']! as ObjectSchema;
      expect(target.properties.single.specName, 'code');
    });

    test('a discriminator mapping to a pointer uses the allocated names', () {
      final doc = _parse({
        'Order': {
          'type': 'object',
          'properties': {
            'pet': {
              'oneOf': [
                _ref('#/components/schemas/Order/\$defs/Cat'),
                _ref('#/components/schemas/Order/\$defs/Dog'),
              ],
              'discriminator': {
                'propertyName': 'kind',
                'mapping': {
                  'cat': '#/components/schemas/Order/\$defs/Cat',
                  'dog': '#/components/schemas/Order/\$defs/Dog',
                },
              },
            },
          },
          r'$defs': {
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
      });
      final pet =
          (doc.schemas['Order']! as ObjectSchema).properties.single.schema
              as OneOfSchema;
      expect(pet.variants.map((v) => v.name), ['OrderCat', 'OrderDog']);
      expect(pet.discriminatorMapping!.values.map((v) => v.split('/').last), [
        'OrderCat',
        'OrderDog',
      ]);
    });

    test('a pointer target survives the discarded allOf siblings', () {
      final doc = _parse({
        'Order': {
          'allOf': [
            {'type': 'string'},
          ],
          'properties': {
            'address': _ref('#/components/schemas/Order/\$defs/Address'),
          },
          r'$defs': {
            'Address': {
              'type': 'object',
              'properties': {
                'status': {
                  'enum': ['a', 'b'],
                },
              },
            },
          },
        },
        'Other': {
          'type': 'object',
          'properties': {
            'address': _ref('#/components/schemas/Order/\$defs/Address'),
          },
        },
      });
      final other = (doc.schemas['Other']! as ObjectSchema).properties.single;
      expect(other.schema.name, 'OrderAddress');
      expect(doc.schemas.keys, contains('OrderAddress'));
      expect(doc.schemas.keys, contains('OrderAddressStatus'));
    });

    test('discarded allOf siblings keep the names their pointers took', () {
      final doc = _parse({
        'Order': {
          'allOf': [
            {'type': 'string'},
          ],
          'properties': {
            'address': _ref('#/components/schemas/Order/\$defs/Address'),
            'Address': {
              'type': 'object',
              'properties': {
                'zip': {'type': 'string'},
              },
            },
          },
          r'$defs': {
            'Address': {
              'type': 'object',
              'properties': {
                'street': {'type': 'string'},
              },
            },
          },
        },
        'Other': {
          'type': 'object',
          'properties': {
            'address': _ref('#/components/schemas/Order/properties/Address'),
          },
        },
      });
      final other = (doc.schemas['Other']! as ObjectSchema).properties.single;
      expect(other.schema.name, 'OrderAddress2');
      expect(
        (doc.schemas['OrderAddress']! as ObjectSchema)
            .properties
            .single
            .specName,
        'street',
      );
      expect(
        (doc.schemas['OrderAddress2']! as ObjectSchema)
            .properties
            .single
            .specName,
        'zip',
      );
    });

    test('a ref resolved by discarded siblings keeps its enums', () {
      final doc = _parse(
        {
          'X': {
            'allOf': [
              {'type': 'string'},
            ],
            'properties': {'p': _ref('#/\$defs/Foo')},
          },
          'Y': {
            'type': 'object',
            'properties': {'p': _ref('#/\$defs/Foo')},
          },
        },
        extra: {
          r'$defs': {
            'Foo': {
              'type': 'object',
              'properties': {
                'status': {
                  'enum': ['a', 'b'],
                },
              },
            },
          },
        },
      );
      expect(doc.schemas.keys, contains('FooStatus'));
    });
  });
}

import 'package:dart_openapi_generator/src/model/openapi_parse_exception.dart';
import 'package:dart_openapi_generator/src/model/schema_object.dart';
import 'package:dart_openapi_generator/src/model/spec_document.dart';
import 'package:dart_openapi_generator/src/parser/openapi_parser.dart';
import 'package:dart_openapi_generator/src/parser/source_map.dart';
import 'package:test/test.dart';

SpecDocument _parse(Map<String, dynamic> schemas) =>
    const OpenApiParser().parse({
      'openapi': '3.1.0',
      'info': {'title': 'Test', 'version': '1.0.0'},
      'paths': <String, dynamic>{},
      'components': {'schemas': schemas},
    }, const SourceMap({}));

Map<String, dynamic> _ref(String pointer) => {r'$ref': pointer};

void main() {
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
  });
}

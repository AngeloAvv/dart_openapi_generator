import 'package:dart_openapi_generator/src/model/all_of_flattening.dart';
import 'package:dart_openapi_generator/src/model/schema_object.dart';
import 'package:dart_openapi_generator/src/parser/openapi_parser.dart';
import 'package:dart_openapi_generator/src/parser/source_map.dart';
import 'package:test/test.dart';

Map<String, dynamic> _ref(String name) => {
  r'$ref': '#/components/schemas/$name',
};

Map<String, SchemaObject> _parse(Map<String, dynamic> schemas) =>
    const OpenApiParser().parse({
      'openapi': '3.1.0',
      'info': {'title': 't', 'version': '1'},
      'paths': <String, dynamic>{},
      'components': {'schemas': schemas},
    }, const SourceMap.empty()).schemas;

void main() {
  const text = {'type': 'string'};
  for (final nested in [false, true]) {
    test(
      'recursive inheritance is independent of declaration order (nested: $nested)',
      () {
        final components = {
          'Root': {
            'type': 'object',
            'properties': {'base': _ref('Base')},
          },
          'Base': {
            'type': 'object',
            'required': ['id'],
            'properties': {'id': text, 'child': _ref('Child')},
            if (nested)
              'patternProperties': {'^x': text}
            else
              'additionalProperties': text,
          },
          'Child': {
            'allOf': [
              if (nested)
                {
                  'allOf': [_ref('Base')],
                }
              else
                _ref('Base'),
              {
                'type': 'object',
                'properties': {'c': text},
              },
            ],
          },
          'Derived': {
            'allOf': [
              _ref('Child'),
              {
                'type': 'object',
                'properties': {'d': text},
              },
            ],
          },
        };
        for (final first in components.keys) {
          final schemas = _parse({first: components[first], ...components});
          final flat = flattenAllOf(schemas['Derived']! as AllOfSchema);
          expect(flat.properties.keys, [
            'id',
            'child',
            'c',
            'd',
          ], reason: first);
          expect(flat.required, contains('id'));
          expect(
            (flat.additionalProperties as PrimitiveSchema).primitiveType,
            'string',
          );
        }
      },
    );
  }

  test('siblings of a reference to an in-progress base are inherited', () {
    final schemas = _parse({
      'Root': {
        'type': 'object',
        'properties': {'base': _ref('Base')},
      },
      'Base': {
        'type': 'object',
        'properties': {'child': _ref('Child')},
      },
      'Child': {
        'allOf': [_ref('Base')],
        'properties': {'label': text},
        'additionalProperties': text,
      },
      'Holder': {
        'type': 'object',
        'properties': {
          'derived': {
            'allOf': [
              _ref('Child'),
              {
                'type': 'object',
                'properties': {'d': text},
              },
            ],
          },
        },
      },
    });
    final flat = flattenAllOf(schemas['HolderDerived']! as AllOfSchema);
    expect(flat.properties.keys, unorderedEquals(['child', 'label', 'd']));
    expect(flat.additionalProperties, isA<PrimitiveSchema>());
  });

  test('a nullable reference to an in-progress base stays nullable', () {
    final components = {
      'Root': {
        'type': 'object',
        'properties': {'base': _ref('Base')},
      },
      'Base': {
        'type': 'object',
        'properties': {'child': _ref('Child')},
      },
      'Child': {
        'allOf': [
          {..._ref('Base'), 'nullable': true},
        ],
      },
    };
    for (final first in components.keys) {
      final document = const OpenApiParser().parse({
        'openapi': '3.0.3',
        'info': {'title': 't', 'version': '1'},
        'paths': {
          for (final name in ['Base', 'Child'])
            '/$name': {
              'post': {
                'operationId': 'post$name',
                'requestBody': {
                  'required': true,
                  'content': {
                    'application/json': {'schema': _ref(name)},
                  },
                },
                'responses': {
                  '204': {'description': 'ok'},
                },
              },
            },
        },
        'components': {
          'schemas': {first: components[first], ...components},
        },
      }, const SourceMap.empty());
      // Operations read the resolver's cache, not the component map.
      final [base, child] = [
        for (final operation in document.operations)
          operation.requestBody!.schema!,
      ];
      expect(
        (child as AllOfSchema).schemas.single,
        isA<ObjectSchema>(),
        reason: first,
      );
      expect(
        isNullableThroughAliases(child, document.schemas),
        isTrue,
        reason: first,
      );
      expect(base.isNullable, isFalse, reason: first);
    }
  });

  test('a cycle of inheritance alone still terminates', () {
    final schemas = _parse({
      'A': {
        'allOf': [_ref('B')],
      },
      'B': {
        'allOf': [_ref('A')],
      },
    });
    for (final schema in schemas.values) {
      expect(isCyclicRef(aliasTarget(schema)), isTrue);
    }
  });

  test('many mutually referencing subtypes share their resolved base', () {
    final children = [for (var i = 0; i < 16; i++) 'Child$i'];
    final schemas = _parse({
      'Root': {
        'type': 'object',
        'properties': {'base': _ref('Base')},
      },
      'Base': {
        'type': 'object',
        'properties': {
          'id': text,
          for (final name in children) name: _ref(name),
        },
      },
      for (final name in children)
        name: {
          'allOf': [
            _ref('Base'),
            {
              'type': 'object',
              'properties': {for (final other in children) other: _ref(other)},
            },
          ],
        },
      'Derived': {
        'allOf': [for (final name in children) _ref(name)],
      },
    });
    final derived = schemas['Derived']! as AllOfSchema;
    expect(flattenAllOf(derived).properties, contains('id'));
    final bases = derived.schemas.cast<AllOfSchema>().map(
      (s) => s.schemas.first,
    );
    expect(bases.toSet(), hasLength(1));
  });
}

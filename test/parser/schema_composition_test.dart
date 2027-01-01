import 'package:dart_openapi_generator/src/model/openapi_parse_exception.dart';
import 'package:dart_openapi_generator/src/model/schema_object.dart';
import 'package:dart_openapi_generator/src/model/spec_document.dart';
import 'package:dart_openapi_generator/src/parser/openapi_parser.dart';
import 'package:dart_openapi_generator/src/parser/source_map.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';

SpecDocument _parse(
  Map<String, Object?> schemas, {
  String version = '3.1.0',
  Map<String, Object?> paths = const {},
}) => const OpenApiParser().parse({
  'openapi': version,
  'info': {'title': 't', 'version': '1'},
  'paths': paths,
  'components': {'schemas': schemas},
}, const SourceMap.empty());

Map<String, Object?> _ref(String name) => {
  r'$ref': '#/components/schemas/$name',
};

Map<String, Object?> _object(List<String> properties) => {
  'type': 'object',
  'properties': {
    for (final name in properties) name: {'type': 'string'},
  },
};

final _pets = {
  'Cat': _object(['kind', 'meows']),
  'Dog': _object(['kind', 'barks']),
};

List<String?> _variants(SpecDocument document, String union) => [
  for (final v in (document.schemas[union]! as OneOfSchema).variants) v.name,
];

void main() {
  group('keywords beside a union', () {
    test('a referenced branch gets a class of its own', () {
      final document = _parse({
        ..._pets,
        'Pet': {
          ..._object(['id']),
          'oneOf': [_ref('Cat'), _ref('Dog')],
        },
      });
      expect(_variants(document, 'Pet'), ['PetCat', 'PetDog']);
      expect(document.schemas['Cat'], isA<ObjectSchema>());
      expect(document.warnings, isEmpty);
    });

    test('a taken name is numbered', () {
      final document = _parse({
        ..._pets,
        'PetCat': _object(['other']),
        'Pet': {
          ..._object(['id']),
          'oneOf': [_ref('Cat'), _ref('Dog')],
        },
      });
      expect(_variants(document, 'Pet').first, 'PetCat2');
    });

    test('an alias of the union has the same variants', () {
      final document = _parse({
        ..._pets,
        'Alias': _ref('Pet'),
        'Pet': {
          ..._object(['id']),
          'oneOf': [_ref('Cat'), _ref('Dog')],
        },
      });
      expect(_variants(document, 'Alias'), _variants(document, 'Pet'));
    });

    test('a variant listed before its union still extends it', () {
      final document = _parse({
        'Circle': {
          'allOf': [
            _ref('Shape'),
            _object(['radius']),
          ],
        },
        'Shape': {
          ..._object(['kind']),
          'oneOf': [_ref('Circle'), _object([])],
        },
      });
      expect(_variants(document, 'Shape').first, 'Circle');
    });

    for (final (first, second) in [('Circle', 'Shape'), ('Shape', 'Circle')]) {
      test('a subtype adding nothing is a variant, $first listed first', () {
        final schemas = {
          'Circle': {
            'allOf': [_ref('Shape')],
          },
          'Shape': {
            ..._object(['kind']),
            'oneOf': [_ref('Circle')],
          },
        };
        final document = _parse({
          first: schemas[first],
          second: schemas[second],
        });
        expect(_variants(document, 'Shape'), ['Circle']);
      });
    }

    test('a non-object branch is kept, with a warning', () {
      final document = _parse({
        ..._pets,
        'Text': {
          ..._object(['id']),
          'oneOf': [
            {'type': 'string'},
            _ref('Cat'),
          ],
        },
      });
      expect(document.warnings.single, contains('Variant 0 of "Text"'));
      expect(_variants(document, 'Text'), [null, 'TextCat']);
    });

    test('a lone non-object branch beside null is warned about', () {
      final document = _parse({
        'Text': {
          ..._object(['id']),
          'anyOf': [
            {'type': 'string'},
            {'type': 'null'},
          ],
        },
      });
      expect(document.warnings.single, contains('"Text"'));
    });

    test('a non-object allOf member is warned about', () {
      final document = _parse({
        ..._pets,
        'Id': {'type': 'string'},
        'Pet': {
          'allOf': [_ref('Id')],
          'oneOf': [_ref('Cat'), _ref('Dog')],
        },
      });
      expect(document.warnings.single, contains('"Pet"'));
      expect(_variants(document, 'Pet'), ['Cat', 'Dog']);
    });

    test('oneOf beside anyOf is warned about', () {
      final document = _parse({
        ..._pets,
        'Both': {
          ..._object(['id']),
          'anyOf': [_ref('Cat'), _ref('Dog')],
          'oneOf': [_ref('Dog')],
        },
      });
      expect(document.warnings.single, contains('"oneOf" is not part'));
      expect(_variants(document, 'Both'), ['BothCat', 'BothDog']);
    });

    test('the warnings reach the build, and the fixture has no more', () async {
      final generated = await generateFixture('schema_composition.yaml');
      expect(generated.warnings, [
        contains('Schema "Both"'),
        contains('Variant 0 of "Text"'),
        contains('allOf member of "AllTrue"'),
        contains('non-200 2xx response'),
      ]);
    });

    test('a component used outside the union is generated as before', () async {
      final generated = await generateFixture('schema_composition.yaml');
      final pet = generated.files['models/any_partial.dart']!;
      expect(pet, contains('final class Cat implements AnyPartial, '));
      expect(pet, isNot(contains('petId')));
    });
  });

  group('keywords beside a \$ref', () {
    Map<String, Object?> extended() => {
      'Base': _object(['b']),
      'Pet': {
        ..._ref('Base'),
        'required': ['extra'],
        'properties': {
          'extra': {'type': 'string'},
        },
      },
    };

    test('are composed from 3.1', () {
      final pet = _parse(extended()).schemas['Pet']! as AllOfSchema;
      expect(pet.schemas, hasLength(2));
    });

    test('are ignored in 3.0', () {
      final schemas = _parse(extended(), version: '3.0.3').schemas;
      expect(schemas['Pet'], isA<ObjectSchema>());
      expect((schemas['Pet']! as ObjectSchema).properties.single.specName, 'b');
    });

    test('annotations keep the shared schema', () {
      final document = _parse({
        'Base': _object(['b']),
        'Holder': {
          'type': 'object',
          'properties': {
            'same': {..._ref('Base'), 'deprecated': true},
          },
        },
      });
      final holder = document.schemas['Holder']! as ObjectSchema;
      expect(holder.properties.single.schema, isA<ObjectSchema>());
      expect(holder.properties.single.schema.name, 'Base');
      expect(document.schemas.keys, ['Base', 'Holder']);
    });
  });

  group('discriminated allOf base', () {
    test('an alias of a mapped subtype is no other variant', () {
      final document = _parse({
        'Animal': {
          ..._object(['kind']),
          'discriminator': {
            'propertyName': 'kind',
            'mapping': {'cat': '#/components/schemas/Cat'},
          },
        },
        'Cat': {
          'allOf': [
            _ref('Animal'),
            _object(['meows']),
          ],
        },
        'Feline': _ref('Cat'),
      });
      expect(_variants(document, 'Animal'), ['Cat']);
    });
  });

  group('boolean schemas', () {
    Matcher failsAt(String pointer, String message) => throwsA(
      isA<OpenApiParseException>()
          .having((e) => e.jsonPointer, 'jsonPointer', pointer)
          .having((e) => e.message, 'message', contains(message)),
    );

    test('a false component that nothing refers to is left out', () {
      expect(_parse({'Never': false}).schemas, isEmpty);
    });

    for (final version in ['3.0.3', '3.1.0']) {
      test('$version: false properties are left out, true ones stay', () {
        final document = _parse({
          'Never': false,
          'P': {
            'type': 'object',
            'properties': {'a': true, 'b': false, 'c': _ref('Never')},
          },
        }, version: version);
        final p = document.schemas['P']! as ObjectSchema;
        expect(p.properties.single.specName, 'a');
        expect(p.properties.single.schema, isA<AnySchema>());
      });
    }

    for (final schema in [false, _ref('Never')]) {
      test('a required property of $schema is an error', () {
        expect(
          () => _parse({
            'Never': false,
            'P': {
              'required': ['a'],
              'properties': {'a': schema},
            },
          }),
          failsAt('#/components/schemas/P/properties/a', 'required'),
        );
      });
    }

    test('false in allOf is an error', () {
      expect(
        () => _parse({
          'P': {
            'allOf': [false],
          },
        }),
        failsAt('#/components/schemas/P/allOf/0', 'matches no value'),
      );
      expect(
        () => _parse({
          'Never': false,
          'P': {
            'allOf': [_ref('Never')],
          },
        }),
        failsAt('#/components/schemas/P/allOf/0', 'matches no value'),
      );
    });

    test('a union of only false branches is an error', () {
      expect(
        () => _parse({
          'P': {
            'oneOf': [false, false],
          },
        }),
        failsAt('#/components/schemas/P/oneOf', 'no value is valid'),
      );
    });

    test('false items stay a list of anything', () {
      final document = _parse({
        'Never': false,
        'A': {'type': 'array', 'items': _ref('Never')},
      }, version: '3.0.3');
      expect((document.schemas['A']! as ArraySchema).items, isA<AnySchema>());
    });

    test('a mapping entry of a false branch is dropped with it', () {
      final document = _parse({
        ..._pets,
        'Never': false,
        'Pet': {
          'oneOf': [_ref('Cat'), _ref('Never')],
          'discriminator': {
            'propertyName': 'kind',
            'mapping': {'no': '#/components/schemas/Never'},
          },
        },
      });
      final pet = document.schemas['Pet']! as OneOfSchema;
      expect(pet.discriminatorMapping, isEmpty);
    });

    Map<String, Object?> operation(Map<String, Object?> operation) => {
      '/a': {
        'get': {
          'operationId': 'a',
          'responses': {
            '204': {'description': 'ok'},
          },
          ...operation,
        },
      },
    };

    const content = {
      'application/json': {'schema': false},
    };
    for (final (where, raw, pointer) in [
      (
        'a parameter',
        {
          'parameters': [
            {'name': 'q', 'in': 'query', 'schema': false},
          ],
        },
        '#/paths/~1a/get/parameters/0/schema',
      ),
      (
        'parameter content',
        {
          'parameters': [
            {'name': 'q', 'in': 'query', 'content': content},
          ],
        },
        '#/paths/~1a/get/parameters/0/content/application~1json/schema',
      ),
      (
        'a request body',
        {
          'requestBody': {'content': content},
        },
        '#/paths/~1a/get/requestBody/content/application~1json/schema',
      ),
      (
        'a response',
        {
          'responses': {
            '200': {'description': 'ok', 'content': content},
          },
        },
        '#/paths/~1a/get/responses/200/content/application~1json/schema',
      ),
      (
        'a header',
        {
          'responses': {
            '200': {
              'description': 'ok',
              'headers': {
                'X': {'schema': false},
              },
            },
          },
        },
        '#/paths/~1a/get/responses/200/headers/X/schema',
      ),
    ]) {
      test('false in $where is an error', () {
        expect(
          () => _parse(const {}, paths: operation(raw)),
          failsAt(pointer, 'matches no value'),
        );
      });
    }
  });
}

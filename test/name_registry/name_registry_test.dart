import 'package:dart_openapi_generator/src/model/schema_object.dart';
import 'package:dart_openapi_generator/src/model/spec_document.dart';
import 'package:dart_openapi_generator/src/name_registry/name_converter.dart';
import 'package:dart_openapi_generator/src/name_registry/name_registry.dart';
import 'package:test/test.dart';

SpecDocument _makeDoc({
  Map<String, SchemaObject> schemas = const {},
  List<OperationItem> operations = const [],
}) => SpecDocument(
  specVersion: '3.0.3',
  title: 'Test',
  baseUrl: '',
  schemas: schemas,
  operations: operations,
  securitySchemes: const {},
);

void main() {
  group('NameRegistry (NAME-01)', () {
    test('is immutable — dartClassName returns consistent values', () {
      final doc = _makeDoc(
        schemas: {'User': const ObjectSchema(properties: [], required: [])},
      );
      final registry = buildNameRegistry(doc);
      expect(registry.dartClassName('User'), equals('User'));
      expect(registry.dartClassName('User'), equals('User'));
    });

    test('dartClassName throws StateError for unknown name', () {
      final registry = buildNameRegistry(_makeDoc());
      expect(() => registry.dartClassName('Unknown'), throwsStateError);
    });

    test('names that convert alike get a deterministic numeric suffix', () {
      final doc = _makeDoc(
        schemas: {
          'UserRequest': const ObjectSchema(properties: [], required: []),
          'user_request': const ObjectSchema(properties: [], required: []),
          'user-request': const ObjectSchema(properties: [], required: []),
        },
      );
      final registry = buildNameRegistry(doc);
      expect(registry.dartClassName('UserRequest'), 'UserRequest');
      expect(registry.dartClassName('user_request'), 'UserRequest2');
      expect(registry.dartClassName('user-request'), 'UserRequest3');
    });

    test('a natural name wins over a suffix another name needs', () {
      final doc = _makeDoc(
        schemas: {
          'user_request': const ObjectSchema(properties: [], required: []),
          'UserRequest': const ObjectSchema(properties: [], required: []),
          'UserRequest2': const ObjectSchema(properties: [], required: []),
        },
      );
      final registry = buildNameRegistry(doc);
      expect(registry.dartClassName('UserRequest2'), 'UserRequest2');
      expect(registry.dartClassName('user_request'), 'UserRequest');
      expect(registry.dartClassName('UserRequest'), 'UserRequest3');
    });

    test(
      'schema names with dots and a leading digit are valid identifiers',
      () {
        final doc = _makeDoc(
          schemas: {
            'com.example.Thing': const ObjectSchema(
              properties: [],
              required: [],
            ),
            '2fa': const ObjectSchema(properties: [], required: []),
            '@': const ObjectSchema(properties: [], required: []),
          },
        );
        final registry = buildNameRegistry(doc);
        expect(registry.dartClassName('com.example.Thing'), 'ComExampleThing');
        expect(registry.dartClassName('2fa'), 'N2fa');
        expect(registry.dartClassName('@'), 'Schema');
      },
    );

    test('schemas named like package:dio exports keep their name', () {
      final doc = _makeDoc(
        schemas: {
          for (final n in ['Response', 'Options', 'FormData', 'Dio'])
            n: const ObjectSchema(properties: [], required: []),
        },
      );
      final registry = buildNameRegistry(doc);
      for (final n in ['Response', 'Options', 'FormData', 'Dio']) {
        expect(registry.dartClassName(n), n);
      }
    });

    test('schemas named like Dart core types are renamed', () {
      final doc = _makeDoc(
        schemas: {
          for (final n in ['List', 'Uri', 'Map', 'Object', 'Error', 'Type'])
            n: const ObjectSchema(properties: [], required: []),
        },
      );
      final registry = buildNameRegistry(doc);
      for (final n in ['List', 'Uri', 'Map', 'Object', 'Error', 'Type']) {
        expect(registry.dartClassName(n), '${n}2');
      }
    });

    test('schemas named like generated classes are renamed', () {
      final doc = _makeDoc(
        schemas: {
          'ApiClient': const ObjectSchema(properties: [], required: []),
          'PetApi': const ObjectSchema(properties: [], required: []),
          'Pet': const ObjectSchema(properties: [], required: []),
        },
      );
      final registry = buildNameRegistry(
        doc,
        reservedClassNames: {'ApiClient', 'PetApi'},
      );
      expect(registry.dartClassName('ApiClient'), 'ApiClient2');
      expect(registry.dartClassName('PetApi'), 'PetApi2');
      expect(registry.dartClassName('Pet'), 'Pet');
    });
  });

  group('NameRegistry field identifiers (#47)', () {
    ObjectSchema obj(List<String> props) => ObjectSchema(
      properties: [
        for (final p in props)
          SchemaProperty(
            specName: p,
            schema: const PrimitiveSchema(primitiveType: 'string'),
            isRequired: false,
          ),
      ],
      required: const [],
    );

    NameRegistry registryFor(List<String> props) =>
        buildNameRegistry(_makeDoc(schemas: {'S': obj(props)}));

    test('non-identifier characters separate words', () {
      final r = registryFor(['@type', 'odata.type', r'$ref', '2fa', 'a/b:c']);
      expect(r.dartFieldName('S', '@type'), 'type');
      expect(r.dartFieldName('S', 'odata.type'), 'odataType');
      expect(r.dartFieldName('S', r'$ref'), 'ref');
      expect(r.dartFieldName('S', '2fa'), 'n2fa');
      expect(r.dartFieldName('S', 'a/b:c'), 'aBC');
    });

    test('a name with nothing identifier-like left falls back to value', () {
      final r = registryFor(['==', '@']);
      expect(r.dartFieldName('S', '=='), 'value');
      expect(r.dartFieldName('S', '@'), 'value2');
    });

    test('case and separator collisions get a numeric suffix', () {
      final r = registryFor(['user_name', 'userName', 'user-name']);
      expect(r.dartFieldName('S', 'user_name'), 'userName');
      expect(r.dartFieldName('S', 'userName'), 'userName2');
      expect(r.dartFieldName('S', 'user-name'), 'userName3');
    });

    test('names of generated members are escaped', () {
      final names = [
        'hashCode',
        'toJson',
        'copyWith',
        'fromJson',
        'runtimeType',
        'toString',
        'noSuchMethod',
      ];
      final r = registryFor(names);
      for (final n in names) {
        expect(r.dartFieldName('S', n), '${n}_');
      }
    });

    test('the same property name is independent across schemas', () {
      final r = buildNameRegistry(
        _makeDoc(
          schemas: {
            'A': obj(['x']),
            'B': obj(['x']),
          },
        ),
      );
      expect(r.dartFieldName('A', 'x'), 'x');
      expect(r.dartFieldName('B', 'x'), 'x');
    });
  });

  group('NameRegistry field names (NAME-04)', () {
    test('field registered for ObjectSchema properties', () {
      final doc = _makeDoc(
        schemas: {
          'User': ObjectSchema(
            properties: [
              const SchemaProperty(
                specName: 'created_at',
                schema: PrimitiveSchema(primitiveType: 'string'),
                isRequired: true,
              ),
            ],
            required: ['created_at'],
          ),
        },
      );
      final registry = buildNameRegistry(doc);
      expect(registry.dartFieldName('User', 'created_at'), equals('createdAt'));
    });

    test('inline request body schema named <OperationId>Request (NAME-04)', () {
      // An operation with operationId 'createPet' and a schema requestBody
      // produces a schema registered under the name 'CreatePetRequest'.
      final requestSchema = const ObjectSchema(properties: [], required: []);
      final doc = SpecDocument(
        specVersion: '3.0.3',
        title: 'Test',
        baseUrl: '',
        schemas: const {},
        operations: [
          OperationItem(
            operationId: 'createPet',
            method: 'post',
            path: '/pets',
            parameters: const [],
            requestBody: RequestBodyObject(
              required: true,
              schema: requestSchema, // NOTE: uses schema, not content map
            ),
            responses: const {},
            tags: const [],
            security: const [],
            additionalMethods: const [],
          ),
        ],
        securitySchemes: const {},
      );
      final registry = buildNameRegistry(doc);
      expect(
        registry.dartClassName('CreatePetRequest'),
        equals('CreatePetRequest'),
      );
    });
  });

  group('NameRegistry collisions (#47)', () {
    ObjectSchema obj(List<String> props) => ObjectSchema(
      properties: [
        for (final p in props)
          SchemaProperty(
            specName: p,
            schema: const PrimitiveSchema(primitiveType: 'string'),
            isRequired: false,
          ),
      ],
      required: const [],
    );

    test('classes never share a file, whatever their case', () {
      final registry = buildNameRegistry(
        _makeDoc(schemas: {'AB': obj([]), 'ab': obj([]), 'a_b2': obj([])}),
      );
      final classes = [
        for (final name in ['AB', 'ab', 'a_b2']) registry.dartClassName(name),
      ];
      expect(classes.toSet(), hasLength(3));
      expect({for (final c in classes) toSnakeCase(c)}, hasLength(3));
    });

    test('a schema and a property joined by a slash do not collide', () {
      final registry = buildNameRegistry(
        _makeDoc(
          schemas: {
            'A': obj(['b/c']),
            'A/b': obj(['c']),
          },
        ),
      );
      expect(registry.dartFieldName('A', 'b/c'), 'bC');
      expect(registry.dartFieldName('A/b', 'c'), 'c');
      expect(() => registry.dartFieldName('A', 'c'), throwsStateError);
    });

    test('schemas cannot take the core error names the output throws', () {
      final registry = buildNameRegistry(
        _makeDoc(schemas: {'Argument.Error': obj([]), 'StateError': obj([])}),
      );
      expect(registry.dartClassName('Argument.Error'), 'ArgumentError2');
      expect(registry.dartClassName('StateError'), 'StateError2');
    });
  });
}

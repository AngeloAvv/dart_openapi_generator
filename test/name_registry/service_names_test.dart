import 'package:dart_openapi_generator/src/model/spec_document.dart';
import 'package:dart_openapi_generator/src/name_registry/service_names.dart';
import 'package:test/test.dart';

SpecDocument _doc(List<String> tags) => SpecDocument(
  specVersion: '3.0.3',
  title: 'Test',
  baseUrl: '',
  schemas: const {},
  operations: [
    for (final tag in tags)
      OperationItem(
        path: '/$tag',
        method: 'get',
        tags: tag.isEmpty ? const [] : [tag],
        parameters: const [],
        responses: const {},
        security: const [],
        additionalMethods: const [],
      ),
  ],
  securitySchemes: const {},
);

const client = 'ApiClient';

void main() {
  group('ServiceNames (#47)', () {
    test('a tag keeps its natural names', () {
      final names = ServiceNames.forDocument(_doc(['pet store']), client);
      expect(names.of('pet store'), (
        className: 'PetStoreApi',
        fileName: 'services/pet_store_api.dart',
        fieldName: 'petStore',
      ));
    });

    test('untagged operations belong to Default', () {
      final names = ServiceNames.forDocument(_doc(['']), client);
      expect(names.of('Default').className, 'DefaultApi');
    });

    test('tags that convert alike get a class, a file and a field each', () {
      final names = ServiceNames.forDocument(
        _doc([r'$foo', 'foo', 'pet.store', 'pet/store']),
        client,
      );
      expect(names.of(r'$foo').className, 'FooApi');
      expect(names.of('foo').className, 'Foo2Api');
      expect(names.of('foo').fieldName, 'foo2');
      expect(names.of('foo').fileName, 'services/foo2_api.dart');
      expect(names.of('pet.store').className, 'PetStoreApi');
      expect(names.of('pet/store').className, 'PetStore2Api');
      expect(names.of('pet/store').fileName, 'services/pet_store2_api.dart');
      expect(names.of('pet/store').fieldName, 'petStore2');
    });

    test('a field never takes the name of an auth helper', () {
      final names = ServiceNames.forDocument(_doc(['bearerAuth']), client);
      expect(names.of('bearerAuth').fieldName, 'bearerAuth2');
    });

    test('a service never takes the name of the client', () {
      final names = ServiceNames.forDocument(_doc([r'$foo', 'foo']), 'Foo2Api');
      expect(names.of(r'$foo').className, 'FooApi');
      expect(names.of('foo').className, 'Foo3Api');
      expect(names.of('foo').fileName, 'services/foo3_api.dart');
      expect(names.of('foo').fieldName, 'foo3');
    });

    test('a tag starting with a digit gets a valid class name', () {
      final names = ServiceNames.forDocument(_doc([r'$2fa']), client);
      expect(names.of(r'$2fa').className, 'N2faApi');
    });

    test('the same document always gets the same names', () {
      final tags = ['b', 'a_b', 'a-b', 'A B'];
      expect(
        ServiceNames.forDocument(_doc(tags), client).classNames,
        ServiceNames.forDocument(
          _doc(tags.reversed.toList()),
          client,
        ).classNames,
      );
    });
  });
}

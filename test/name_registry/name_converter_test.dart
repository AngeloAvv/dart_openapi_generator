import 'package:dart_openapi_generator/src/name_registry/name_converter.dart';
import 'package:test/test.dart';

void main() {
  group('toPascalCase (NAME-02)', () {
    test(
      'snake_case → PascalCase',
      () => expect(toPascalCase('my_schema'), 'MySchema'),
    );
    test(
      'kebab-case → PascalCase',
      () => expect(toPascalCase('payment-method'), 'PaymentMethod'),
    );
    test(
      'space separated → PascalCase',
      () => expect(toPascalCase('user profile'), 'UserProfile'),
    );
    test(
      'already PascalCase → preserved',
      () => expect(toPascalCase('User'), 'User'),
    );
    test(
      'SCREAMING_SNAKE → PascalCase',
      () => expect(toPascalCase('SCREAMING_SNAKE'), 'ScreamingSnake'),
    );
    test('single word lowercase', () => expect(toPascalCase('user'), 'User'));
    test('empty string → empty string', () => expect(toPascalCase(''), ''));
  });

  group('toLowerCamelCase (NAME-02)', () {
    test(
      'snake_case → lowerCamelCase',
      () => expect(toLowerCamelCase('created_at'), 'createdAt'),
    );
    test(
      'kebab-case → lowerCamelCase',
      () => expect(toLowerCamelCase('user-id'), 'userId'),
    );
    test(
      'single word → lowercase',
      () => expect(toLowerCamelCase('Name'), 'name'),
    );
    test('empty string → empty string', () => expect(toLowerCamelCase(''), ''));
  });

  group('non-identifier characters (#47)', () {
    test('separate words in PascalCase', () {
      expect(toPascalCase('com.example.Thing'), 'ComExampleThing');
      expect(toPascalCase('@type'), 'Type');
      expect(toPascalCase(r'$ref'), 'Ref');
      expect(toPascalCase('pets/list:all'), 'PetsListAll');
      expect(toPascalCase('café'), 'Caf');
    });

    test('toClassIdentifier prefixes digits and never returns empty', () {
      expect(toClassIdentifier('2fa'), 'N2fa');
      expect(toClassIdentifier('@'), 'Schema');
      expect(toClassIdentifier('Function'), 'Function_');
    });

    test('toMemberIdentifier prefixes digits and escapes members', () {
      expect(toMemberIdentifier('2fa'), 'n2fa');
      expect(toMemberIdentifier('=='), 'value');
      expect(toMemberIdentifier('hashCode'), 'hashCode_');
      expect(toMemberIdentifier('class'), 'class_');
      expect(toMemberIdentifier('odata.type'), 'odataType');
    });

    test('tagToSnake makes a file-safe fragment', () {
      expect(tagToSnake('pet.store'), 'pet_store');
      expect(tagToSnake('Pet Store'), 'pet_store');
      expect(tagToSnake('pet-store'), 'pet_store');
    });
  });
}

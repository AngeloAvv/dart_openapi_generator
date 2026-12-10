import 'package:dart_openapi_generator/src/parser/operation_naming.dart';
import 'package:test/test.dart';

void main() {
  group('operationBaseName', () {
    test('uses the operationId', () {
      expect(operationBaseName('getUser', 'get', '/users'), 'GetUser');
    });

    test('falls back to the method and path without an operationId', () {
      expect(operationBaseName(null, 'get', '/users/{id}'), 'GetUsersId');
      expect(operationBaseName('', 'get', '/users/{id}'), 'GetUsersId');
    });

    test(
      'falls back to the method and path when nothing of the id is left',
      () {
        expect(operationBaseName('@@@', 'get', '/users'), 'GetUsers');
      },
    );
  });
}

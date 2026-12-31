import 'package:dart_openapi_generator/src/name_registry/keyword_escaper.dart';
import 'package:test/test.dart';

void main() {
  group('escapeKeyword (NAME-03)', () {
    test('class → class_', () => expect(escapeKeyword('class'), 'class_'));
    test('enum → enum_', () => expect(escapeKeyword('enum'), 'enum_'));
    test('null → null_', () => expect(escapeKeyword('null'), 'null_'));
    test('return → return_', () => expect(escapeKeyword('return'), 'return_'));
    test('async → async_', () => expect(escapeKeyword('async'), 'async_'));
    test('await → await_', () => expect(escapeKeyword('await'), 'await_'));
    test(
      'default → default_',
      () => expect(escapeKeyword('default'), 'default_'),
    );
    test('new → new_', () => expect(escapeKeyword('new'), 'new_'));
    test(
      'userId (non-keyword) → unchanged',
      () => expect(escapeKeyword('userId'), 'userId'),
    );
    test(
      'MyClass (non-keyword) → unchanged',
      () => expect(escapeKeyword('MyClass'), 'MyClass'),
    );
    test('kDartKeywords contains expected entries', () {
      expect(
        kDartKeywords,
        containsAll([
          'class',
          'enum',
          'null',
          'return',
          'async',
          'await',
          'new',
          'default',
          'base',
          'when',
        ]),
      );
    });
    test('base → base_', () => expect(escapeKeyword('base'), 'base_'));
    test('when → when_', () => expect(escapeKeyword('when'), 'when_'));
  });

  group('escapeEnumValue (#47)', () {
    test('copyWith is a valid enum value: enums have no copyWith', () {
      expect(escapeEnumValue('copyWith'), 'copyWith');
    });
    test('members the generated enum declares are escaped', () {
      for (final name in [
        'values',
        'index',
        'fromJson',
        'toJson',
        'hashCode',
      ]) {
        expect(escapeEnumValue(name), '${name}_');
      }
    });
    test('keywords are escaped', () {
      expect(escapeEnumValue('class'), 'class_');
    });
  });

  test('the names of the classes that read streams are reserved', () {
    expect(
      kReservedClassNames,
      containsAll([
        'BytesBuilder',
        'EventSink',
        'LineSplitter',
        'StackTrace',
        'StreamController',
        'StreamTransformer',
        'Utf8Decoder',
      ]),
    );
  });

  test('the core error names the generated code throws are reserved', () {
    expect(
      kReservedClassNames,
      containsAll(['ArgumentError', 'StateError', 'FormatException']),
    );
  });
}

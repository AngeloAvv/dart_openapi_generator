import 'package:dart_openapi_generator/src/decimal_type.dart';
import 'package:dart_openapi_generator/src/generator/service_generator.dart';
import 'package:dart_openapi_generator/src/generator/strong_scalars.dart';
import 'package:dart_openapi_generator/src/layout/model_layout.dart';
import 'package:dart_openapi_generator/src/model/spec_document.dart';
import 'package:dart_openapi_generator/src/name_registry/name_registry.dart';
import 'package:dart_openapi_generator/src/uuid_type.dart';
import 'package:test/test.dart';

void main() {
  group('importsIn', () {
    List<String> imports(String source) => StrongScalars().importsIn(source);
    const decimal = [StrongScalars.decimalImport];

    for (final (name, source) in [
      ('a path literal', "_dio.get('/types/Decimal/x');"),
      ('a parenthesised literal', "_dio.get('/types/(Decimal)');"),
      ('a key literal', "m['a Decimal'] = m[\"(Decimal)\"];"),
      ('a line comment', 'f(); // a Decimal\n/// a Decimal\ng();'),
      ('a block comment', 'f(); /* a /* nested */ Decimal */ g();'),
      ('a raw string', "r'\${Decimal}' + r\"\$Decimal \\\";"),
      ('an escaped \$', "'\\\${Decimal} \\\$Decimal';"),
      (
        'a triple quoted string',
        "'''it's\n(Decimal)''';\n\"\"\"Decimal\"\"\";",
      ),
      ('an escaped quote', "'a\\' (Decimal)';"),
      (
        'a string nested in an interpolation',
        "'\${f('(Decimal)', {1: \"}\"})} (Decimal)';",
      ),
      ('a longer identifier', 'toDecimal(MyDecimal, Decimals, \$Decimal);'),
    ]) {
      test('ignores $name', () => expect(imports(source), isEmpty));
    }

    for (final (name, source) in [
      ('an interpolation', "'a \${Decimal.parse(x)} b';"),
      ('a \$name interpolation', "'a \$Decimal';"),
      ('braces in an interpolation', "'\${f({'}': '{'}, Decimal.zero)}';"),
      (
        'a string interpolated in an interpolation',
        "'\${f('\${Decimal.zero}')}';",
      ),
      ('a type after a string', "f('//', '/*', Decimal.zero);"),
      ('a type after a comment', '// it\'s\nDecimal x;'),
    ]) {
      test('finds $name', () => expect(imports(source), decimal));
    }

    test('finds UuidValue in code only', () {
      expect(imports("f('(UuidValue)');"), isEmpty);
      expect(imports('UuidValue id;'), [StrongScalars.uuidImport]);
    });

    test('names no package of a disabled type', () {
      final scalars = StrongScalars(
        decimalType: DecimalType.string,
        uuidType: UuidType.string,
      );
      expect(scalars.importsIn('Decimal a; UuidValue b;'), isEmpty);
    });
  });

  test('a path naming a strong type imports no package', () {
    const doc = SpecDocument(
      specVersion: '3.0.3',
      title: 'Test',
      baseUrl: 'https://api.example.com',
      schemas: {},
      securitySchemes: {},
      operations: [
        OperationItem(
          path: '/types/(Decimal)',
          method: 'get',
          operationId: 'getType',
          tags: ['types'],
          parameters: [],
          requestBody: null,
          responses: {
            '204': ResponseObject(statusCode: '204', mediaType: null),
          },
          security: [],
        ),
      ],
    );
    final registry = buildNameRegistry(doc);
    final source =
        ServiceGenerator(
          registry,
          ModelLayout.build(doc, registry),
        ).generate(doc)['services/types_api.dart']!;
    expect(source, contains('/types/(Decimal)'));
    expect(source, isNot(contains(StrongScalars.decimalImport)));
  });
}

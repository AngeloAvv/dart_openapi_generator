import 'package:dart_openapi_generator/src/model/schema_object.dart';
import 'package:dart_openapi_generator/src/parser/ref_resolver.dart';
import 'package:dart_openapi_generator/src/parser/schema_parser.dart';
import 'package:dart_openapi_generator/src/parser/source_map.dart';
import 'package:test/test.dart';

SchemaParser _parser() {
  const sourceMap = SourceMap.empty();
  return SchemaParser(sourceMap, RefResolver(const {}, sourceMap));
}

void main() {
  group('schema description', () {
    test('a named schema keeps its description', () {
      final schema = _parser().parse(
        {'type': 'object', 'description': 'A user.', 'title': 'User title'},
        '#',
        name: 'User',
      );
      expect(schema.description, 'A user.');
    });

    test('a named schema falls back to its title', () {
      final schema = _parser().parse(
        {'type': 'string', 'title': 'A handle'},
        '#',
        name: 'Handle',
      );
      expect(schema.description, 'A handle');
    });

    test('a blank description falls back to the title', () {
      final schema = _parser().parse(
        {'type': 'string', 'description': '  ', 'title': 'A handle'},
        '#',
        name: 'Handle',
      );
      expect(schema.description, 'A handle');
    });

    test('an inline schema does not take its title as description', () {
      final schema = _parser().parse({'type': 'string', 'title': 'X'}, '#');
      expect(schema.description, isNull);
    });

    test('a property carries the description written on it', () {
      final schema =
          _parser().parse({
                'type': 'object',
                'properties': {
                  'email': {'type': 'string', 'description': 'The email.'},
                  'id': {'type': 'string'},
                },
              }, '#')
              as ObjectSchema;
      final byName = {for (final p in schema.properties) p.specName: p};
      expect(byName['email']!.description, 'The email.');
      expect(byName['id']!.description, isNull);
    });
  });
}

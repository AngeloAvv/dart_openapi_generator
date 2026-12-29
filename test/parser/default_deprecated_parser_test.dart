import 'package:dart_openapi_generator/src/model/all_of_flattening.dart';
import 'package:dart_openapi_generator/src/model/schema_object.dart';
import 'package:dart_openapi_generator/src/parser/openapi_parser.dart';
import 'package:dart_openapi_generator/src/parser/source_map.dart';
import 'package:test/test.dart';

void main() {
  const schemas = <String, dynamic>{
    'Count': {'type': 'integer', 'default': 1},
    'Alias': {r'$ref': '#/components/schemas/Count'},
    'Old': {'type': 'string', 'deprecated': true, 'description': 'Gone.'},
    'Older': {r'$ref': '#/components/schemas/Old'},
    'Base': {
      'type': 'object',
      'properties': {
        'size': {'type': 'integer'},
      },
    },
    'Child': {
      'allOf': [
        {r'$ref': '#/components/schemas/Base'},
        {
          'type': 'object',
          'properties': {
            'size': {'type': 'integer', 'default': 9, 'deprecated': true},
          },
        },
      ],
    },
    'Holder': {
      'type': 'object',
      'properties': {
        'inline': {'type': 'integer', 'default': 5},
        'sibling': {r'$ref': '#/components/schemas/Count', 'default': 2},
        'component': {r'$ref': '#/components/schemas/Alias'},
        'wrapped': {
          'allOf': [
            {r'$ref': '#/components/schemas/Count'},
          ],
        },
        'none': {'type': 'integer', 'default': null},
        'cleared': {r'$ref': '#/components/schemas/Count', 'default': null},
      },
    },
  };

  final document = const OpenApiParser().parse({
    'openapi': '3.1.0',
    'info': {'title': 't', 'version': '1'},
    'paths': {
      '/a': {
        'get': {
          'operationId': 'a',
          'deprecated': true,
          'parameters': [
            {r'$ref': '#/components/parameters/Page', 'deprecated': true},
            {
              'name': 'old',
              'in': 'query',
              'schema': {r'$ref': '#/components/schemas/Older'},
            },
            {
              'name': 'count',
              'in': 'header',
              'schema': {r'$ref': '#/components/schemas/Alias'},
            },
          ],
          'responses': <String, dynamic>{},
        },
      },
    },
    'components': {
      'schemas': schemas,
      'parameters': {
        'Page': {
          'name': 'page',
          'in': 'query',
          'schema': {'type': 'integer'},
        },
      },
    },
  }, const SourceMap.empty());

  test('the nearest default of a property is recorded', () {
    final holder = document.schemas['Holder'] as ObjectSchema;
    expect(
      {for (final p in holder.properties) p.specName: p.constraints['default']},
      {
        'inline': 5,
        'sibling': 2,
        'component': 1,
        'wrapped': 1,
        'none': null,
        'cleared': null,
      },
    );
  });

  test('a redeclaration in an allOf keeps its default and deprecation', () {
    final size =
        flattenAllOf(
          document.schemas['Child'] as AllOfSchema,
        ).properties['size']!;
    expect(size.constraints, {'default': 9, 'deprecated': true});
  });

  group('the default of a property several members declare', () {
    Map<String, dynamic> x(int value) => {
      'type': 'object',
      'properties': {
        'x': {'type': 'integer', 'default': value},
      },
    };
    Map<String, dynamic> ref(String name) => {
      r'$ref': '#/components/schemas/$name',
    };

    Object? defaultOfX(Map<String, dynamic> schemas) {
      final document = const OpenApiParser().parse({
        'openapi': '3.1.0',
        'info': {'title': 't', 'version': '1'},
        'paths': <String, dynamic>{},
        'components': {'schemas': schemas},
      }, SourceMap.empty());
      final root = document.schemas['Root'] as AllOfSchema;
      return flattenAllOf(root).properties['x']!.constraints['default'];
    }

    test('does not depend on an inline allOf around a member', () {
      for (final first in [
        ref('Base'),
        {
          'allOf': [ref('Base')],
        },
        {
          'allOf': [
            {
              'allOf': [ref('Base')],
            },
          ],
        },
      ]) {
        expect(
          defaultOfX({
            'Base': x(1),
            'Other': x(2),
            'Root': {
              'allOf': [first, ref('Other')],
            },
          }),
          1,
        );
      }
    });

    test('comes from the shortest path to a shared composition', () {
      final other = {'type': 'object', 'properties': <String, dynamic>{}};
      expect(
        defaultOfX({
          'Shared': {
            'allOf': [x(1), other],
          },
          'Middle': {
            'allOf': [ref('Shared'), x(2)],
          },
          'Deep': {
            'allOf': [ref('Middle'), other],
          },
          'Root': {
            'allOf': [ref('Deep'), ref('Shared')],
          },
        }),
        1,
      );
    });
  });

  test('deprecated components are listed with their description', () {
    expect(document.deprecatedSchemas, {'Old': 'Gone.', 'Older': 'Gone.'});
  });

  test('operations and parameters carry deprecation and default', () {
    final operation = document.operations.single;
    expect(operation.deprecated, isTrue);
    expect(
      {
        for (final p in operation.parameters)
          p.name: (p.deprecated, p.defaultValue),
      },
      {'page': (true, null), 'old': (true, null), 'count': (false, 1)},
    );
  });
}

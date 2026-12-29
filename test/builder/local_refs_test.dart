import 'dart:io';

import 'package:build/build.dart';
import 'package:build_test/build_test.dart';
import 'package:dart_openapi_generator/builder.dart';
import 'package:dart_openapi_generator/src/model/openapi_parse_exception.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('local_refs');
    addTearDown(() => dir.deleteSync(recursive: true));
  });

  void write(String path, String content) {
    File(p.join(dir.path, path))
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
  }

  Builder build(String spec) {
    write('api.yaml', 'openapi: 3.1.0\n$spec');
    return dartOpenApiBuilder(
      BuilderOptions({
        'input_spec': p.join(dir.path, 'api.yaml'),
        'output_dir': 'lib/generated',
      }),
    );
  }

  test(
    'response headers follow chains and resolve schemas in the header file',
    () {
      write('response.yaml', r'''
description: ok
headers:
  X-Id:
    $ref: 'headers/common.yaml#/Id'
''');
      write('headers/common.yaml', r'''
Id:
  $ref: '#/Local'
Local:
  schema:
    $ref: 'types.yaml#/Id'
''');
      write('headers/types.yaml', 'Id: {type: string, enum: [a, b]}');
      final builder = build(r'''
paths:
  /:
    get:
      responses:
        '200':
          $ref: response.yaml
''');
      expect(
        builder.buildExtensions.values.single,
        contains('lib/generated/models/id.dart'),
      );
    },
  );

  test(
    'the build tracks transitive inputs and uses their current contents',
    () async {
      const base = 'test/fixtures/local_refs';
      final builder = dartOpenApiBuilder(
        BuilderOptions({
          'input_spec': '$base/api.yaml',
          'output_dir': 'lib/generated',
        }),
      );
      final inputs = {
        for (final name in ['api.yaml', 'team.yaml', 'schemas/people.json'])
          'pkg|$base/$name': File('$base/$name').readAsStringSync(),
      };
      final result = await testBuilders([builder], inputs);
      expect(
        result.readerWriter.testing.inputsTracked,
        containsAll(inputs.keys.map(AssetId.parse)),
      );
      final updated = await testBuilders(
        [builder],
        {
          ...inputs,
          'pkg|$base/team.yaml':
              'type: object\nproperties:\n  updated: {type: boolean}',
        },
        flattenOutput: true,
      );
      final source = updated.readerWriter.testing.readString(
        AssetId('pkg', 'lib/generated/models/team.dart'),
      );
      expect(source, contains('final bool? updated;'));
      expect(source, isNot(contains(' lead;')));
    },
  );

  for (final missing in [true, false]) {
    test('build tracks a newly referenced ${missing ? "missing" : "malformed"} '
        'file through failure and repair', () async {
      // The factory reads from disk, while BuildStep tracks package assets.
      final root = Directory('test').createTempSync('watch_refs_');
      addTearDown(() => root.deleteSync(recursive: true));
      final base = p.split(root.path).join('/');
      final api = File('$base/api.yaml');
      final model = File('$base/user.yaml');
      api.writeAsStringSync('''
openapi: 3.1.0
components:
  schemas:
    User: {type: object}
''');
      final builder = dartOpenApiBuilder(
        BuilderOptions({'input_spec': api.path, 'output_dir': 'lib/generated'}),
      );
      api.writeAsStringSync(r'''
openapi: 3.1.0
components:
  schemas:
    User: {$ref: user.yaml}
''');
      if (!missing) model.writeAsStringSync('properties: [');
      final id = AssetId('pkg', '$base/user.yaml');
      Future<TestBuilderResult> rebuild() => testBuilders(
        [builder],
        {
          'pkg|$base/api.yaml': api.readAsStringSync(),
          if (model.existsSync()) id.toString(): model.readAsStringSync(),
        },
        flattenOutput: true,
      );

      final failed = await rebuild();
      expect(failed.succeeded, isFalse);
      expect(failed.errors.join(), contains('user.yaml'));
      expect(failed.readerWriter.testing.inputsTracked, contains(id));

      model.writeAsStringSync(
        'type: object\nproperties:\n  name: {type: string}',
      );
      final repaired = await rebuild();
      expect(repaired.succeeded, isTrue);
      expect(repaired.readerWriter.testing.inputsTracked, contains(id));
      expect(
        repaired.readerWriter.testing.readString(
          AssetId('pkg', 'lib/generated/models/user.dart'),
        ),
        contains('final String? name;'),
      );
    });
  }

  test('a component importing a recursive file supplies its public name', () {
    write('person.yaml', r'''
type: object
properties:
  parent:
    $ref: '#'
''');
    final builder = build(r'''
components:
  schemas:
    Account:
      $ref: person.yaml
    Group:
      type: object
      properties:
        member:
          $ref: './person.yaml#'
''');
    expect(
      builder.buildExtensions.values.single.where(
        (path) => path.contains('/models/'),
      ),
      unorderedEquals([
        'lib/generated/models/account.dart',
        'lib/generated/models/group.dart',
      ]),
    );
  });

  for (final (ref, reason) in [
    ('https://example.com/a.yaml', 'Remote'),
    ('HTTP://example.com/a.yaml#/Foo', 'Remote'),
    ('//example.com/a.yaml', 'Remote'),
    ('missing.yaml', 'missing.yaml'),
    ('bad.yaml', 'Cannot parse'),
    ('file.yaml#anchor', 'JSON Pointer'),
    ('file.yaml#/Bad', 'target not found'),
    ('file.yaml#/List/01', 'valid index'),
    ('file.yaml#/List/0', 'must be an object'),
  ]) {
    test('a nested error for $ref includes its caller and source line', () {
      write(
        'nested/part.yaml',
        'type: object\nproperties:\n  name:\n    \$ref: "$ref"',
      );
      write('nested/bad.yaml', 'foo: [');
      write('nested/file.yaml', 'List: [true]');
      expect(
        () => build(r'''
components:
  schemas:
    Person:
      $ref: nested/part.yaml
'''),
        throwsA(
          isA<OpenApiParseException>()
              .having((e) => e.message, 'message', contains(reason))
              .having(
                (e) => e.jsonPointer,
                'caller',
                endsWith('nested/part.yaml#/properties/name'),
              )
              .having((e) => e.sourceSpan?.start.line, 'line', 3),
        ),
      );
    });
  }

  test(
    'a path item cycle across files fails even through equivalent paths',
    () {
      write('items/a.yaml', r"$ref: 'b.yaml#/B'");
      write('items/b.yaml', r"B: {$ref: '../items/a.yaml#'}");
      expect(
        () => build(r'''
paths:
  /items:
    $ref: items/a.yaml
'''),
        throwsA(
          isA<OpenApiParseException>().having(
            (e) => e.message,
            'message',
            contains('Circular'),
          ),
        ),
      );
    },
  );

  test('a multipart header cannot hide a remote reference', () {
    write('header.yaml', r'''
content:
  application/json:
    schema:
      $ref: 'https://example.com/Header.json'
''');
    expect(
      () => build(r'''
paths:
  /upload:
    post:
      requestBody:
        content:
          multipart/form-data:
            encoding:
              data:
                headers:
                  X-Meta:
                    $ref: header.yaml
'''),
      throwsA(
        isA<OpenApiParseException>().having(
          (e) => e.message,
          'message',
          contains('Remote'),
        ),
      ),
    );
  });

  test('discriminator mappings in another file follow renamed variants', () {
    write('event.yaml', r'''
oneOf:
  - $ref: 'cat.yaml'
  - $ref: '#/components/schemas/Dog'
discriminator:
  propertyName: kind
  mapping:
    feline: cat.yaml
    canine: '#/components/schemas/Dog'
  defaultMapping: cat.yaml
components:
  schemas:
    Dog:
      type: object
      properties:
        kind: {type: string}
''');
    write('cat.yaml', 'type: object\nproperties:\n  kind: {type: string}');
    final builder = build(r'''
components:
  schemas:
    Dog: {type: string}
    Cat: {type: string}
    Event:
      $ref: event.yaml
''');
    expect(
      builder.buildExtensions.values.single,
      contains('lib/generated/models/event.dart'),
    );
  });

  test(
    'encoded paths and pointers distinguish literal escapes and separators',
    () {
      write('my types.yaml', r'''
Foo/Bar~:
  type: string
Foo%20Bar:
  type: integer
''');
      final builder = build(r'''
components:
  schemas:
    Record:
      properties:
        first:
          $ref: 'my%20types.yaml#/Foo~1Bar~0'
        second:
          $ref: 'my types.yaml#/Foo%2520Bar'
        example:
          type: object
          example:
            $ref: 'https://example.com/data'
''');
      expect(
        builder.buildExtensions.values.single,
        containsAll([
          'lib/generated/models/foo_bar.dart',
          'lib/generated/models/foo20bar.dart',
        ]),
      );
    },
  );

  test('a stand-alone YAML flow mapping is a valid file target', () {
    write(
      'settings.yml',
      '{type: object, properties: {flag: {type: boolean}}}',
    );
    final builder = build(r'''
components:
  schemas:
    Settings:
      $ref: settings.yml
''');
    expect(
      builder.buildExtensions.values.single,
      contains('lib/generated/models/settings.dart'),
    );
  });

  test('an alias cycle with no schema is reported before generation', () {
    write('a.yaml', r'$ref: b.yaml');
    write('b.yaml', r'$ref: a.yaml');
    expect(
      () => build(r'''
components:
  schemas:
    Loop:
      $ref: a.yaml
'''),
      throwsA(
        isA<OpenApiParseException>().having(
          (e) => e.message,
          'message',
          contains('Circular'),
        ),
      ),
    );
  });

  for (final (pointer, definition) in [
    (r'#/$defs/Loop', '\$defs:\n  Loop:\n    \$ref: back.yaml'),
    ('#/components/schemas/Loop', '    Loop:\n      \$ref: back.yaml'),
  ]) {
    test('an alias loop back to the entry pointer $pointer is reported', () {
      write('back.yaml', '\$ref: "api.yaml$pointer"');
      expect(
        () => build('''
components:
  schemas:
    Holder:
      properties:
        value:
          \$ref: '$pointer'
$definition
'''),
        throwsA(
          isA<OpenApiParseException>().having(
            (e) => e.message,
            'message',
            contains('Circular'),
          ),
        ),
      );
    });
  }

  test('an imported discriminator base still dispatches to allOf subtypes', () {
    write('models/animal.yaml', r'''
type: object
properties:
  kind: {type: string}
discriminator:
  propertyName: kind
  mapping:
    feline: cat.yaml
''');
    write('models/cat.yaml', r'''
allOf:
  - $ref: animal.yaml
  - type: object
    properties:
      color: {type: string}
''');
    final builder = build(r'''
components:
  schemas:
    Animal:
      $ref: models/animal.yaml
    Cat:
      $ref: models/cat.yaml
''');
    expect(
      builder.buildExtensions.values.single.where(
        (path) => path.contains('/models/'),
      ),
      ['lib/generated/models/animal.dart'],
    );
  });
}

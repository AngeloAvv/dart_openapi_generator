import 'dart:io';

import 'package:dart_openapi_generator/src/builder/open_api_builder.dart';
import 'package:dart_openapi_generator/src/date_time_converter.dart';
import 'package:dart_openapi_generator/src/generator_config.dart';
import 'package:dart_openapi_generator/src/model_class_modifier.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory directory;

  setUp(() => directory = Directory.systemTemp.createTempSync('links_test'));
  tearDown(() => directory.deleteSync(recursive: true));

  /// The dartdoc of the generated services of a spec whose `start` operation
  /// has the response [links], with [files] next to it.
  String docs(String links, {Map<String, String> files = const {}}) {
    final spec = File(p.join(directory.path, 'api.yaml'))..writeAsStringSync('''
openapi: 3.2.0
info: {title: Links, version: 1.0.0}
paths:
  /start:
    get:
      operationId: start
      responses:
        '204':
          description: OK
          links:
$links
  /users:
    get: {operationId: listUsers, responses: {'204': {description: OK}}}
  /files:
    \$ref: '#/components/pathItems/Files'
components:
  pathItems:
    Files:
      get: {operationId: listFiles, responses: {'204': {description: OK}}}
      additionalOperations:
        PROPFIND: {operationId: findFiles, responses: {'204': {description: OK}}}
''');
    for (final MapEntry(:key, :value) in files.entries) {
      File(p.join(directory.path, key)).writeAsStringSync(value);
    }
    final output = OpenApiBuilder.generateFiles(
      GeneratorConfig(
        inputSpec: spec.path,
        outputDir: 'lib/generated',
        clientName: 'ApiClient',
        dateTimeConverter: DateTimeConverter.iso8601,
        modelClassModifier: ModelClassModifier.final$,
        debugLogging: false,
      ),
    );
    return output.files['services/default_api.dart']!;
  }

  for (final (ref, method) in [
    ('#/paths/~1files/get', 'listFiles'),
    ('#/components/pathItems/Files/get', 'listFiles'),
    ('#/paths/~1files/additionalOperations/PROPFIND', 'findFiles'),
    ('#/components/pathItems/Files/additionalOperations/PROPFIND', 'findFiles'),
    ('api.yaml#/paths/~1users/get', 'listUsers'),
  ]) {
    test('operationRef $ref names $method', () {
      expect(
        docs("            Next: {operationRef: '$ref'}"),
        contains('/// - `Next` (`204`): call `DefaultApi.$method`.'),
      );
    });
  }

  test('an operationRef belongs to the file that declares the link', () {
    final source = docs(
      "            Local: {\$ref: 'other.yaml#/Local'}\n"
      "            Entry: {\$ref: 'other.yaml#/Entry'}",
      files: {
        'other.yaml': '''
Local: {operationRef: '#/paths/~1users/get'}
Entry: {operationRef: 'api.yaml#/paths/~1users/get'}
''',
      },
    );
    expect(source, contains('`Local` (`204`): call `#/paths/~1users/get`.'));
    expect(source, contains('`Entry` (`204`): call `DefaultApi.listUsers`.'));
  });

  test('constants are documented as written', () {
    final source = docs(r'''
            Ticks: {operationId: listUsers, requestBody: 'Run `dart run`.'}
            Edge: {operationId: listUsers, requestBody: '`a`'}
            Lines: {operationId: listUsers, requestBody: "a\n\tb"}
            Spaces: {operationId: listUsers, requestBody: 'one two three four five  six seven eight nine ten eleven twelve'}
            Map: {operationId: listUsers, requestBody: {a: [1, null]}}
''');
    expect(source, contains('``Run `dart run`.``'));
    expect(source, contains('`` `a` ``'));
    expect(source, contains(r'`"a\n\tb"`'));
    expect(
      source,
      contains(
        '`one two three four five  six seven eight nine ten eleven twelve`',
      ),
    );
    expect(source, contains('`{"a":[1,null]}`'));
  });

  test('an explicit null body is documented, a missing one is not', () {
    final source = docs('''
            Explicit: {operationId: listUsers, requestBody: null}
            Missing: {operationId: listUsers}
''');
    expect(
      source.replaceAll(RegExp(r'\n\s*///  '), ''),
      contains(
        '`Explicit` (`204`): call `DefaultApi.listUsers` with the body = `null`.',
      ),
    );
    expect(source, contains('`Missing` (`204`): call `DefaultApi.listUsers`.'));
  });
}

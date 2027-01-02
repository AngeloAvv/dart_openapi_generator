import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixtures.dart';

/// `allOf` and `anyOf` around a `$ref`, and the code that calls for no analyzer
/// warning.
void main() {
  late Map<String, String> files;

  setUpAll(() async {
    final dir = Directory.systemTemp.createTempSync('wrappers');
    addTearDown(() => dir.deleteSync(recursive: true));
    final spec = File(p.join(dir.path, 'spec.yaml'))..writeAsStringSync(r'''
openapi: 3.1.0
info: {title: T, version: "1"}
paths:
  /codes/{code}:
    get:
      operationId: listCodes
      tags: [codes]
      parameters:
        - {name: code, in: path, required: true, schema: {anyOf: [{$ref: '#/components/schemas/Code'}, {type: 'null'}]}}
        - {name: all, in: query, required: true, schema: {allOf: [{$ref: '#/components/schemas/Code'}]}}
        - {name: any, in: query, required: true, schema: {anyOf: [{$ref: '#/components/schemas/Code'}, {type: 'null'}]}}
        - {name: one, in: header, required: true, schema: {oneOf: [{$ref: '#/components/schemas/Code'}, {type: 'null'}]}}
        - {name: ids, in: cookie, schema: {allOf: [{$ref: '#/components/schemas/Names'}]}}
        - {name: box, in: query, required: true, schema: {anyOf: [{$ref: '#/components/schemas/Box'}, {type: 'null'}]}}
        - {name: wrapper, in: query, schema: {allOf: [{$ref: '#/components/schemas/Wrapper'}]}}
      responses: {'204': {description: ok}}
  /tags:
    get:
      operationId: listTags
      tags: [tags]
      parameters:
        - {name: names, in: query, schema: {$ref: '#/components/schemas/Names'}}
        - {name: sort, in: query, schema: {$ref: '#/components/schemas/Sort'}}
        - {name: boxes, in: header, schema: {$ref: '#/components/schemas/Boxes'}}
        - {name: price, in: query, content: {application/json: {schema: {type: number, format: decimal}}}}
      responses: {'204': {description: ok}}
  /notes:
    post:
      operationId: addNote
      tags: [notes]
      responses:
        '200': {description: ok, content: {application/json: {schema: {type: integer}}}}
        '201': {description: ok, content: {application/json: {schema: {type: string}}}}
components:
  schemas:
    Code: {type: string}
    Names: {type: array, items: {type: string}}
    Sort: {type: string, enum: [asc, desc]}
    Box: {type: object, properties: {a: {type: string}}}
    Boxes: {type: array, items: {$ref: '#/components/schemas/Box'}}
    Wrapper: {allOf: [{$ref: '#/components/schemas/Code'}]}
''');
    files = (await generateFixture(spec.path)).files;
  });

  test('a reference is typed as its target, nullable where null is', () {
    final api = files['services/codes_api.dart']!;
    for (final parameter in [
      'String code,',
      'required String all,',
      'required String? any,',
      'required String? one,',
      'List<String>? ids,',
      // A model keeps its class.
      'required Box box,',
      'String? wrapper,',
    ]) {
      expect(api, contains(parameter));
    }
    expect(api, isNot(contains("'../models/code.dart'")));
    expect(api, contains("'../models/box.dart'"));
  });

  test('an array component imports its items only', () {
    final api = files['services/tags_api.dart']!;
    expect(api, isNot(contains('names.dart')));
    expect(api, isNot(contains('boxes.dart')));
    expect(api, contains("'../models/box.dart'"));
  });

  test('a value inside a null check is read without ?.', () {
    final api = files['services/tags_api.dart']!;
    expect(api, contains('sort.toJson()'));
    expect(api, isNot(contains('sort?.')));
  });

  test('a Decimal JSON number does not import dart:convert', () {
    expect(files['services/tags_api.dart'], isNot(contains('dart:convert')));
  });

  test('a string that is never null is not compared with it', () {
    final api = files['services/notes_api.dart']!;
    expect(api, contains("final data = response.data ?? '';"));
    expect(api, isNot(matches(r"\?\? '';\s+if \(data == null\)")));
  });
}

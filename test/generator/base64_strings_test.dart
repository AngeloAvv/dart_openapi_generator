import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixtures.dart';

/// Which schemas are generated as `Uint8List`.
void main() {
  late Map<String, String> files;
  late List<String> warnings;

  setUpAll(() async {
    final dir = Directory.systemTemp.createTempSync('base64');
    addTearDown(() => dir.deleteSync(recursive: true));
    final spec = File(p.join(dir.path, 'spec.yaml'))..writeAsStringSync('''
openapi: 3.0.3
info: {title: T, version: "1"}
paths: {}
components:
  schemas:
    Model:
      type: object
      properties:
        byte: {type: string, format: byte, nullable: true}
        encoded: {type: string, contentEncoding: Base64Url}
        media: {type: string, format: byte, contentMediaType: image/png}
        binary: {type: string, format: binary, contentEncoding: base64}
        quoted: {type: string, contentEncoding: quoted-printable}
        number: {type: integer, format: byte}
        literal: {type: string, format: base64url}
        choices: {type: string, format: byte, enum: [aGk=]}
        union:
          oneOf:
            - {type: array, items: {type: string, format: byte}}
            - {type: string, format: byte}
        bad: {type: string, format: byte, default: '!'}
        padded: {type: string, format: byte, default: 'AB=='}
        good: {type: string, format: byte, default: aGk}
    UrlModel:
      type: object
      additionalProperties: {type: string, contentEncoding: base64url}
      patternProperties:
        '^x-': {type: string, format: byte}
''');
    final output = await generateFixture(spec.path);
    files = output.files;
    warnings = output.warnings;
  });

  test('format byte and base64 encodings are bytes', () {
    final model = files['models/model.dart']!;
    for (final field in [
      'Uint8List? byte;',
      'Uint8List? encoded;',
      'Uint8List? media;',
      'String? binary;',
      'String? quoted;',
      'int? number;',
      'String? literal;',
    ]) {
      expect(model, contains('final $field'));
    }
    expect(model, contains('encoded!._toBase64Url()'));
    expect(model, isNot(contains('Uint8List? choices;')));
  });

  test('a union names its branches after the bytes', () {
    final union = files['models/model_union.dart']!;
    expect(union, contains('final class ModelUnionBytes '));
    expect(union, contains('final class ModelUnionBytesList '));
  });

  test('a default that is not base64 is not applied', () {
    final model = files['models/model.dart']!;
    expect(model, contains("json['good'] : 'aGk'"));
    expect(model, isNot(contains("json['bad'] : '!'")));
    expect(warnings, contains(contains('bad')));
    // Only a real decoding sees the padding bits.
    expect(model, isNot(contains("json['padded'] : 'AB=='")));
    expect(warnings, contains(contains('padded')));
  });

  test('both alphabets in one map are one type', () {
    expect(
      files['models/url_model.dart'],
      contains('final Map<String, Uint8List> additionalProperties;'),
    );
  });
}

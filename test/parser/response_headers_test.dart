import 'dart:io';

import 'package:dart_openapi_generator/src/model/schema_object.dart';
import 'package:dart_openapi_generator/src/model/spec_document.dart';
import 'package:dart_openapi_generator/src/parser/openapi_parser.dart';
import 'package:dart_openapi_generator/src/parser/spec_sniffer.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';

void main() {
  late SpecDocument document;

  setUpAll(() async {
    final sniffed = sniffSpec(
      File(await fixturePath('responses.yaml')).readAsBytesSync(),
    );
    document = parseSpec(sniffed.map, sniffed.sourceMap).document;
  });

  ResponseObject response(String operationId, String status) =>
      document.operations
          .firstWhere((op) => op.operationId == operationId)
          .responses[status]!;

  test('declared headers are kept, without Content-Type', () {
    final headers = response('getItem', '200').headers;
    expect(headers.map((h) => h.name), contains('X-Rate-Limit'));
    expect(headers.map((h) => h.name), isNot(contains('Content-Type')));
    final limit = headers.firstWhere((h) => h.name == 'X-Rate-Limit');
    expect(limit.required, isTrue);
    expect(limit.description, 'Requests left.');
    expect(limit.schema, isA<PrimitiveSchema>());
    expect(headers.firstWhere((h) => h.name == 'X-Cached').deprecated, isTrue);
  });

  test('a header component and a header of a response component', () {
    final etag = response(
      'getItem',
      '200',
    ).headers.firstWhere((h) => h.name == 'ETag');
    expect(etag.required, isTrue);
    expect(etag.description, 'Version of the item.');
    expect(response('createItem', '400').headers.single.name, 'X-Field');
  });

  test('a header described by content has no schema', () {
    final extra = response(
      'getItem',
      '200',
    ).headers.firstWhere((h) => h.name == 'X-Extra');
    expect(extra.schema, isNull);
  });

  test('a 201 with a schema of its own has a model of its own', () {
    expect(response('getShape', '200').modelSuffix, isNull);
    expect(response('getShape', '201').modelSuffix, 'Status201Response');
    expect(
      document.schemas.keys,
      containsAll(['GetShapeResponse', 'GetShapeStatus201Response']),
    );
  });
}

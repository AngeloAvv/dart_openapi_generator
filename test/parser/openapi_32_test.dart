import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dart_openapi_generator/src/model/schema_object.dart';
import 'package:dart_openapi_generator/src/parser/openapi_parser.dart';
import 'package:dart_openapi_generator/src/parser/spec_sniffer.dart';
import 'package:dart_openapi_generator/src/model/spec_document.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

Future<String> _fixturesDir() async {
  final packageUri = await Isolate.resolvePackageUri(
    Uri.parse('package:dart_openapi_generator/'),
  );
  // packageUri points to lib/ inside the package root
  return p.join(packageUri!.toFilePath(), '..', 'test', 'fixtures');
}

SpecDocument _parseYaml(String yaml) {
  final bytes = Uint8List.fromList(utf8.encode(yaml));
  final sniff = sniffSpec(bytes);
  final sourceMap = switch (sniff) {
    YamlSniffResult(:final sourceMap) => sourceMap,
    JsonSniffResult(:final sourceMap) => sourceMap,
  };
  return const OpenApiParser().parse(sniff.map, sourceMap);
}

void main() {
  group('OpenAPI 3.2 features (PARSE-08)', () {
    test('in:querystring parameter parsed and stored correctly', () {
      const yaml = '''
openapi: "3.2.0"
info:
  title: Test
  version: v1
paths:
  /search:
    get:
      operationId: search
      parameters:
        - name: q
          in: querystring
          required: false
          schema:
            type: string
      responses:
        "200":
          description: OK
''';
      final doc = _parseYaml(yaml);
      final op = doc.operations.first;
      expect(op.parameters.first.location, equals('querystring'));
    });

    test('empty response schema {} → AnySchema', () {
      const yaml = '''
openapi: "3.0.3"
info:
  title: Test
  version: v1
paths:
  /devices:
    post:
      operationId: registerDevice
      responses:
        "201":
          description: Device registered
          content:
            application/json:
              schema: {}
''';
      final doc = _parseYaml(yaml);
      final op = doc.operations.first;
      expect(op.responses['201']!.schema, isA<AnySchema>());
    });

    test('empty request body schema {} → AnySchema', () {
      const yaml = '''
openapi: "3.0.3"
info:
  title: Test
  version: v1
paths:
  /items:
    post:
      operationId: createItem
      requestBody:
        content:
          application/json:
            schema: {}
      responses:
        "201":
          description: Created
''';
      final doc = _parseYaml(yaml);
      final op = doc.operations.first;
      expect(op.requestBody!.schema, isA<AnySchema>());
    });

    test(
      'QUERY parsed as a full operation on 3.2 spec (from fixture)',
      () async {
        final dir = await _fixturesDir();
        final fixtureFile = File(p.join(dir, 'openapi_32_features.yaml'));
        final bytes = fixtureFile.readAsBytesSync();
        final sniff = sniffSpec(bytes);
        final sourceMap = switch (sniff) {
          YamlSniffResult(:final sourceMap) => sourceMap,
          JsonSniffResult(:final sourceMap) => sourceMap,
        };
        final doc = const OpenApiParser().parse(sniff.map, sourceMap);
        // The fixture includes a non-standard verb (query:) under a path item;
        // verify it keeps its request body.
        expect(
          doc.operations.any(
            (op) => op.method == 'query' && op.requestBody != null,
          ),
          isTrue,
        );
      },
    );
  });
}

import 'dart:convert';

import 'package:dart_openapi_generator/src/model/spec_document.dart';
import 'package:dart_openapi_generator/src/parser/openapi_parser.dart';
import 'package:dart_openapi_generator/src/parser/spec_sniffer.dart';
import 'package:test/test.dart';

SpecDocument _parse(String yaml) {
  final sniff = sniffSpec(utf8.encode(yaml));
  final sourceMap = switch (sniff) {
    YamlSniffResult(:final sourceMap) => sourceMap,
    JsonSniffResult(:final sourceMap) => sourceMap,
  };
  return const OpenApiParser().parse(sniff.map, sourceMap);
}

const _head = '''
openapi: 3.0.3
info: {title: T, version: "1"}
''';

const _ok = "responses: {'204': {description: ok}}";

void main() {
  group('top-level servers', () {
    test('variables are substituted by their default in baseUrl', () {
      final doc = _parse('''
$_head
servers:
  - url: https://{region}.api.example.com/v1
    variables: {region: {default: eu, enum: [eu, us]}}
paths: {}
''');
      expect(doc.baseUrl, 'https://eu.api.example.com/v1');
    });

    test('every server and its variables are kept', () {
      final doc = _parse('''
$_head
servers:
  - url: https://{region}.api.example.com/v1
    description: Production
    variables:
      region: {default: eu, enum: [eu, us], description: Region}
  - url: https://sandbox.example.com/v1
paths: {}
''');
      expect(doc.servers.map((s) => s.url), [
        'https://{region}.api.example.com/v1',
        'https://sandbox.example.com/v1',
      ]);
      expect(doc.servers.map((s) => s.defaultUrl), [
        'https://eu.api.example.com/v1',
        'https://sandbox.example.com/v1',
      ]);
      final region = doc.servers.first.variables['region']!;
      expect(doc.servers.first.description, 'Production');
      expect(region.defaultValue, 'eu');
      expect(region.enumValues, ['eu', 'us']);
      expect(region.description, 'Region');
    });

    test('a default missing from enum is added to it', () {
      final doc = _parse('''
$_head
servers:
  - url: https://{r}.example.com
    variables: {r: {default: eu, enum: [us]}}
paths: {}
''');
      expect(doc.servers.single.variables['r']!.enumValues, ['eu', 'us']);
    });

    test('no servers block leaves baseUrl empty', () {
      final doc = _parse('$_head\npaths: {}\n');
      expect(doc.servers, isEmpty);
      expect(doc.baseUrl, '');
    });
  });

  group('operation servers', () {
    final spec = '''
$_head
servers:
  - url: https://api.example.com
paths:
  /ping:
    get: {$_ok}
  /files:
    servers: [{url: https://files.example.com}]
    get: {$_ok}
    post:
      servers: [{url: https://upload.example.com}]
      $_ok
''';

    OperationItem op(SpecDocument doc, String path, String method) =>
        doc.operations.singleWhere((o) => o.path == path && o.method == method);

    test('without servers an operation has none of its own', () {
      expect(op(_parse(spec), '/ping', 'get').servers, isEmpty);
    });

    test('path-level servers apply to its operations', () {
      final servers = op(_parse(spec), '/files', 'get').servers;
      expect(servers.map((s) => s.url), ['https://files.example.com']);
    });

    test('operation-level servers win over path-level ones', () {
      final servers = op(_parse(spec), '/files', 'post').servers;
      expect(servers.map((s) => s.url), ['https://upload.example.com']);
    });
  });

  group('additional operation servers (3.2)', () {
    final spec = '''
openapi: 3.2.0
info: {title: T, version: "1"}
paths:
  /a:
    servers: [{url: https://path.example.com}]
    get:
      servers: [{url: https://get.example.com}]
      $_ok
    query:
      servers: [{url: https://query.example.com}]
      $_ok
    x-internal: true
    additionalOperations:
      PURGE: {$_ok}
  /b:
    get: {$_ok}
    query: {$_ok}
''';

    OperationItem op(SpecDocument doc, String path, String method) =>
        doc.operations.singleWhere((o) => o.path == path && o.method == method);

    test('an additional operation keeps its own servers', () {
      final servers = op(_parse(spec), '/a', 'query').servers;
      expect(servers.map((s) => s.url), ['https://query.example.com']);
    });

    test('without its own, it takes the path item servers, not the verb', () {
      final doc = _parse(spec);
      expect(op(doc, '/a', 'get').servers.map((s) => s.url), [
        'https://get.example.com',
      ]);
      expect(op(doc, '/a', 'purge').servers.map((s) => s.url), [
        'https://path.example.com',
      ]);
    });

    test('with no servers anywhere it has none', () {
      expect(op(_parse(spec), '/b', 'query').servers, isEmpty);
    });
  });
}

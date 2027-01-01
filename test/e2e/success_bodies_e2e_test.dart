import 'package:dart_openapi_generator/src/http_client_type.dart';
import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// How successful responses are typed and decoded, through each HTTP client
/// (see `driver/success_bodies_driver.dart`).
void main() {
  final results = <HttpClientType, Map<String, String>>{};
  final generated =
      <HttpClientType, ({Map<String, String> files, List<String> warnings})>{};

  setUpAll(() async {
    await Future.wait([
      for (final client in HttpClientType.values)
        () async {
          final output = await generateFixture(
            'success_bodies.yaml',
            httpClient: client,
          );
          generated[client] = output;
          results[client] = Map<String, String>.from(
            await runGeneratedDriver(output.files, 'success_bodies_driver.dart')
                as Map,
          );
        }(),
    ]);
  });

  /// The plain method of [operation], and its dartdoc.
  String method(String operation) => methodSource(
    generated[HttpClientType.dio]!.files['services/default_api.dart']!,
    operation,
  );

  test('the plain method has the type of the data of its twin', () {
    for (final (operation, type) in [
      ('getMaybe', 'Cat?'),
      ('getCreated', 'Object?'),
      ('getSame', 'Cat'),
      ('getRangeEmpty', 'Cat?'),
      ('getRangeOther', 'Object?'),
      ('getDefaultOnly', 'Cat'),
      ('getDefaultError', 'Cat'),
      ('getCat', 'Cat'),
    ]) {
      expect(method(operation), contains('Future<$type> $operation('));
      expect(
        method('${operation}WithResponse'),
        contains('Future<ApiResponse<$type>> ${operation}WithResponse('),
      );
    }
  });

  test('ranges with a schema that is not binary are typed', () {
    expect(method('getAnyRange'), contains('Future<Cat> getAnyRange('));
    expect(method('sendAnyRange'), contains('Cat body, {'));
    expect(method('sendApplicationRange'), contains('Future<Cat> '));
    expect(method('getTextRange'), contains('Future<String> getTextRange('));
    for (final operation in [
      'getBinary',
      'getBinaryRef',
      'getBinary31',
      'getBareRange',
      'getImageRange',
      'getConcrete',
    ]) {
      expect(method(operation), contains('Future<Uint8List> $operation('));
    }
    expect(method('sendBinary31'), contains('Object body, {'));
  });

  test('a range beside a JSON body adds no JSON method', () {
    final service =
        generated[HttpClientType.dio]!.files['services/default_api.dart']!;
    expect(method('sendConcrete'), contains('Cat body, {'));
    expect(method('sendConcreteAny'), contains('Object body, {'));
    expect(method('sendConcreteAny'), contains('required String contentType'));
    expect(service, isNot(contains('Dog body, {')));
  });

  test('a JSON media type without a schema is a value of any type', () {
    expect(
      method('sendSchemaless'),
      contains('Future<Object?> sendSchemaless(\n    Object body, {'),
    );
    expect(
      method('putSchemaless'),
      allOf(contains('Future<Object?> '), contains('Object? body,')),
    );
    expect(
      generated[HttpClientType.dio]!.warnings,
      isNot(contains(contains('schema'))),
    );
  });

  test('ApiDecodingException is a runtime type, exported with the others', () {
    final output = generated[HttpClientType.dio]!;
    expect(
      output.files['api_exception.dart'],
      contains('final class ApiDecodingException extends ApiException {'),
    );
    expect(
      output.files['generated.dart'],
      contains("export 'api_exception.dart';"),
    );
    expect(output.files.keys, contains('models/api_decoding_exception2.dart'));
    expect(
      output.warnings,
      contains(contains('generated as "ApiDecodingException2"')),
    );
  });

  test('one helper guards the decoding, where there is one to guard', () {
    final service =
        generated[HttpClientType.dio]!.files['services/default_api.dart']!;
    expect('T _decodeBody<T>('.allMatches(service), hasLength(1));
    expect(service, contains('} on ApiException {\n    rethrow;'));
    // A value of any type is returned as it arrived.
    expect(method('sendSchemaless'), isNot(contains('_decodeBody')));
    expect(method('sendAnyRange'), isNot(contains('_decodeBody')));
    expect(service, isNot(contains('ApiTransportErrorKind.unknown')));
  });

  for (final client in HttpClientType.values) {
    group(client.name, () {
      void expectAll(Map<String, String> expected) {
        for (final MapEntry(:key, :value) in expected.entries) {
          expect(results[client]![key], value, reason: key);
        }
      }

      /// [expectAll] for both methods of each operation.
      void expectBoth(Map<String, String> expected) => expectAll({
        for (final MapEntry(:key, :value) in expected.entries) ...{
          key: value,
          '$key twin': value,
        },
      });

      test('a response without a body is null', () {
        expectBoth({
          'maybe 200': 'Cat tabby',
          'maybe 204': 'null',
          'rangeEmpty 200': 'Cat tabby',
          'rangeEmpty 202': 'null',
        });
      });

      test('each body is decoded with the schema of its status', () {
        expectBoth({
          'created 200': 'Cat tabby',
          'created 201': 'Dog woof',
          'same 201': 'Cat tabby',
          'rangeOther 200': 'Cat tabby',
          'rangeOther 206': 'Dog woof',
          'defaultOnly 201': 'Cat tabby',
        });
        expectAll({
          'defaultError 200': 'Cat tabby',
          'defaultError 500':
              'GetDefaultErrorDefaultException 500 {"bark":"woof"}',
        });
      });

      test('a body that does not fit is an ApiDecodingException', () {
        expectBoth({
          'missing': 'decoding 200 ArgumentError {"x":1}',
          'wrongType': 'decoding 200 TypeError {"kind":5}',
          'notAnObject': 'decoding 200 TypeError [1]',
          'union': 'decoding 200 FormatException {"x":1}',
          'enum': 'decoding 200 ArgumentError "green"',
          'list': 'decoding 200 ArgumentError [{"x":1}]',
          'map': 'decoding 200 TypeError {"a":{"kind":5}}',
          'enumList': 'decoding 200 ArgumentError ["green"]',
          'stringList': 'decoding 200 TypeError {"tags":[1]}',
          'date': 'decoding 200 FormatException "never"',
        });
      });

      test('a missing mandatory body is an ApiDecodingException', () {
        // Dio delivers an absent JSON body as null, package:http too.
        expectBoth({'noBody': 'decoding 200 StateError null'});
      });

      test('the exception keeps the response and the original error', () {
        expect(
          results[client]!['details'],
          '200 | [abc] | GET | /cat | {x: 1} | true | '
          'ApiDecodingException: GET http://127.0.0.1/cat returned 200 with a '
          'body that does not decode',
        );
      });

      test('an error body that does not decode keeps the HTTP error', () {
        expect(
          results[client]!['badError'],
          'ApiResponseException | 400 | [abc] | {"x":1}',
        );
      });

      test('stream items and event data fail alike', () {
        expectAll({
          'lines': 'Cat tabby, decoding 200 ArgumentError {"x":1}',
          'cutLine': r'decoding 200 FormatException "{\"kind\":"',
          'event 0': r'decoding 200 ArgumentError "{\"x\":1}"',
          'event 0 again': r'decoding 200 ArgumentError "{\"x\":1}"',
          'event 1': 'decoding 200 FormatException "{"',
        });
      });

      test('a range is read and sent as JSON', () {
        expectBoth({'anyRange': 'Cat tabby'});
        expectAll({
          'anyRange 404': 'Dog woof',
          'sendAnyRange': 'application/json {"kind":"tabby"}',
          'sendConcrete': 'application/json {"kind":"tabby"}',
          'sendApplicationRange':
              'Cat tabby / application/json {"kind":"tabby"}',
        });
      });

      test('a string under a range is the text, or the JSON string', () {
        expectBoth({
          'textPlain': 'plain words',
          'textNumber': '42',
          'textQuoted': '"quoted"',
          'textJson': 'unquoted',
          'textEmpty': '',
        });
        expectAll({'textError': 'gone', 'jsonError': 'gone'});
      });

      test('binary, bare and other ranges stay bytes', () {
        expectAll({
          'binary': 'bytes raw',
          'binaryRef': 'bytes raw',
          'binary31': 'bytes raw',
          'bareRange': 'bytes raw',
          'imageRange': 'bytes raw',
          'concrete': 'bytes raw',
        });
      });

      test('JSON without a schema is sent and received', () {
        expectAll({
          'schemaless': '[1,{"a":null}] / application/json {"n":1}',
          'schemaless 400': '{"title":"no"}',
          'optional schemaless': 'ok / application/vnd.thing+json [1]',
        });
      });
    });
  }
}

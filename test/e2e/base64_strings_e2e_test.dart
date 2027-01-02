import 'dart:convert';

import 'package:dart_openapi_generator/src/http_client_type.dart';
import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// Base64 strings as `Uint8List` in every position, through each HTTP client
/// (see `driver/base64_driver.dart`).
void main() {
  final results = <HttpClientType, Map<String, Object?>>{};
  late Map<String, String> files;

  setUpAll(() async {
    await Future.wait([
      for (final client in HttpClientType.values)
        () async {
          final output = await generateFixture(
            'base64_strings.yaml',
            httpClient: client,
          );
          if (client == HttpClientType.dio) files = output.files;
          results[client] = Map<String, Object?>.from(
            await runGeneratedDriver(output.files, 'base64_driver.dart') as Map,
          );
        }(),
    ]);
  });

  test('base64 strings are bytes, other strings stay strings', () {
    final model = files['models/payload.dart']!;
    for (final field in [
      'Uint8List data;',
      'Uint8List url;',
      'Uint8List? encoded;',
      'Uint8List? image;',
      'Uint8List? typed;',
      'Uint8List? maybe;',
      'Uint8List? preset;',
      'Uint8List? blob;',
      'Blob? nullableBlob;',
      'Kind? kind;',
      'String? quoted;',
      'String? text;',
      'List<Uint8List>? list;',
      'List<Uint8List?>? nullableList;',
      'List<List<Uint8List>>? nested;',
      'Map<String, Uint8List>? map;',
      'Map<String, Uint8List?>? nullableMap;',
      'Map<String, List<Uint8List>>? mapOfLists;',
      'Map<String, Uint8List>? patterned;',
    ]) {
      expect(model, contains('final $field'));
    }
    expect(files['models/blob.dart'], contains('typedef Blob = Uint8List;'));
    expect(files['models/either.dart'], contains('final class EitherBytes'));
    expect(files['models/payload_choice.dart'], contains('PayloadChoiceBytes'));
    expect(files['models/kind.dart'], contains('enum Kind'));
  });

  test('only the helpers a file needs are written', () {
    final form = files['models/form_map.dart']!;
    expect(form, contains("import 'dart:convert';"));
    expect(form, contains("import 'dart:typed_data';"));
    expect(form, isNot(contains('_toBase64Url')));
    expect(files['models/blob.dart'], isNot(contains('dart:convert')));
    expect(files['models/blob.dart'], contains("import 'dart:typed_data';"));
  });

  for (final client in HttpClientType.values) {
    group(client.name, () {
      Object? result(String key) => results[client]![key];
      Map<String, Object?> decoded(String key) =>
          jsonDecode(result(key)! as String) as Map<String, Object?>;

      test('each value is written in its alphabet', () {
        final json = decoded('toJson');
        expect(json['data'], '+//+Pj8=');
        expect(json['url'], '-__-Pj8=');
        expect(json['nested'], [
          ['-__-Pj8='],
        ]);
        expect(json['nullableList'], [null, 'Zw==']);
        expect(json['nullableMap'], {'k': null, 'l': 'aA=='});
        expect(json['quoted'], 'a=3Db');
        expect(result('payload sent'), result('toJson'));
      });

      test('models round-trip and compare the content of the bytes', () {
        for (final key in [
          'equal',
          'same hash',
          'payload',
          'other bytes are unequal',
          'other nested bytes are unequal',
          'value variants',
        ]) {
          expect(result(key), true, reason: key);
        }
        expect(result('preset'), 'hello');
        expect(result('default'), 'hello');
      });

      test('decoding takes both alphabets, no padding and line breaks', () {
        expect(
          result('lenient'),
          List.filled(4, '251,255,254,62,63').join(';'),
        );
        expect(result('empty'), 0);
      });

      test('invalid base64 in a response is an ApiDecodingException', () {
        for (final key in [
          'invalid a',
          'invalid ab=c',
          'invalid no!',
          'bare invalid',
        ]) {
          expect(result(key), 'decoding FormatException', reason: key);
        }
        expect(result('not a string'), startsWith('decoding'));
        expect(result('invalid header'), 'FormatException');
      });

      test('bare bodies are encoded and decoded', () {
        expect(result('bare'), '251,255,254,62,63');
        expect(result('bare sent'), '"+//+Pj8="');
        expect(result('bare null'), null);
        expect(result('bare null sent'), '');
        expect(result('bare nullable sent'), '"+//+Pj8="');
        expect(result('bare list'), '104,105;null');
        expect(result('bare list sent'), '["+//+Pj8="]');
        expect(result('bare map'), '104,105');
        expect(result('bare map sent'), '{"k":"-__-Pj8="}');
      });

      test('parameters are encoded for their place in the request', () {
        expect(result('params'), 'hi hi,yo');
        expect(result('path'), '/params/%2B%2F%2F%2BPj8%3D');
        expect(result('q'), '+//+Pj8=');
        final query = result('query')! as String;
        expect(query, contains('q=%2B%2F%2F%2BPj8%3D'));
        expect(query, contains('u=-__-Pj8%3D'));
        expect(query, contains('list=%2B%2F%2F%2BPj8%3D&list=aGk%3D'));
        expect(query, contains('filter=%5B%22%2B%2F%2F%2BPj8%3D%22%5D'));
        expect(result('x-blob'), '+//+Pj8=');
        expect(result('x-list'), '+//+Pj8=,aGk=');
        expect(result('x-text'), '+//+Pj8=');
        expect(result('cookie'), 'session=%2B%2F%2F%2BPj8%3D');
      });

      test('form and multipart fields hold base64 text', () {
        expect(
          result('form sent'),
          'data=%2B%2F%2F%2BPj8%3D&list=%2B%2F%2F%2BPj8%3D&list=aGk%3D'
          '&url=-__-Pj8%3D',
        );
        expect(result('form map sent'), 'k=%2B%2F%2F%2BPj8%3D');
        final parts = result('multipart sent')! as String;
        expect(parts, contains('name="data"\r\n\r\n+//+Pj8=\r\n'));
        expect(parts, contains('name="list"\r\n\r\naGk=\r\n'));
        expect(parts, contains('name="typed"\r\n\r\n+//+Pj8=\r\n'));
        expect(parts, isNot(contains('filename')));
      });

      test('bytes nested in a map-only form are base64 text', () {
        expect(
          result('multipart map sent'),
          contains('name="outer[inner]"\r\n\r\naGk=\r\n'),
        );
        final parts = result('multipart objects sent')! as String;
        expect(parts, contains('name="outer[b]"\r\n\r\naGk=\r\n'));
        expect(parts, contains('name="outer[u]"\r\n\r\neW8=\r\n'));
      });

      test('bytes in a union that also takes a list stay bytes', () {
        expect(result('union one'), '"/w=="');
        expect(result('union many'), '["/w=="]');
      });

      test('stream items are decoded', () {
        expect(result('lines'), 'hi,yo');
      });
    });
  }
}

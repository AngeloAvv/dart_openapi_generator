import 'package:dart_openapi_generator/src/model/media_type.dart';
import 'package:test/test.dart';

void main() {
  group('classifyMediaType', () {
    for (final (mediaType, kind) in [
      ('application/json', MediaTypeKind.json),
      ('application/json; charset=utf-8', MediaTypeKind.json),
      ('Application/JSON', MediaTypeKind.json),
      ('application/problem+json', MediaTypeKind.json),
      ('application/vnd.api+json', MediaTypeKind.json),
      ('application/merge-patch+json; charset=utf-8', MediaTypeKind.json),
      ('application/x-www-form-urlencoded', MediaTypeKind.formUrlEncoded),
      (
        'application/x-www-form-urlencoded; charset=utf-8',
        MediaTypeKind.formUrlEncoded,
      ),
      ('multipart/form-data', MediaTypeKind.multipart),
      ('text/plain', MediaTypeKind.text),
      ('text/csv; charset=utf-8', MediaTypeKind.text),
      ('application/xml', MediaTypeKind.text),
      ('application/atom+xml', MediaTypeKind.text),
      ('application/octet-stream', MediaTypeKind.other),
      ('image/png', MediaTypeKind.other),
      ('image/*', MediaTypeKind.other),
      ('*/*', MediaTypeKind.other),
      ('multipart/mixed', MediaTypeKind.other),
      ('application/jsonl', MediaTypeKind.other),
    ]) {
      test('$mediaType → ${kind.name}', () {
        expect(classifyMediaType(mediaType), kind);
      });
    }
  });

  group('selectMediaType', () {
    test('returns null for an empty content map', () {
      expect(selectMediaType(const []), isNull);
    });

    test('JSON wins over every other kind, wherever it is declared', () {
      expect(
        selectMediaType(const [
          'multipart/form-data',
          'application/x-www-form-urlencoded',
          'application/xml',
          'application/json',
        ]),
        'application/json',
      );
    });

    test('a JSON variant counts as JSON', () {
      expect(
        selectMediaType(const [
          'application/x-www-form-urlencoded',
          'application/vnd.api+json',
        ]),
        'application/vnd.api+json',
      );
    });

    test('url-encoded wins over multipart', () {
      expect(
        selectMediaType(const [
          'multipart/form-data',
          'application/x-www-form-urlencoded',
        ]),
        'application/x-www-form-urlencoded',
      );
    });

    test('multipart wins over the untyped kinds', () {
      expect(
        selectMediaType(const ['application/xml', 'multipart/form-data']),
        'multipart/form-data',
      );
    });

    test('a concrete media type wins over a range', () {
      expect(selectMediaType(const ['*/*', 'image/png']), 'image/png');
      expect(
        selectMediaType(const ['application/*', 'text/plain']),
        'text/plain',
      );
      expect(selectMediaType(const ['image/*', '*/*']), 'image/*');
      expect(
        selectMediaType(const ['*/*', 'application/*+json']),
        'application/*+json',
      );
    });

    test('a range that includes JSON is */* or application/*', () {
      for (final range in const ['*/*', 'Application/*; charset=utf-8']) {
        expect(isJsonRange(range), isTrue, reason: range);
      }
      for (final other in const ['image/*', 'text/*', 'application/json']) {
        expect(isJsonRange(other), isFalse, reason: other);
      }
    });

    test('otherwise the first declared media type, in spec order', () {
      expect(
        selectMediaType(const ['text/plain', 'application/octet-stream']),
        'text/plain',
      );
    });
  });

  test('streamFormatOf tells the sequential media types', () {
    for (final (mediaType, format) in const [
      ('text/event-stream', StreamFormat.serverSentEvents),
      ('Text/Event-Stream; charset=utf-8', StreamFormat.serverSentEvents),
      ('application/jsonl', StreamFormat.lines),
      ('application/x-ndjson', StreamFormat.lines),
      ('application/ndjson', StreamFormat.lines),
      ('application/json-seq', StreamFormat.jsonSequence),
      ('application/geo+json-seq', StreamFormat.jsonSequence),
      ('application/json', null),
      ('text/plain', null),
    ]) {
      expect(streamFormatOf(mediaType), format, reason: mediaType);
    }
  });
}

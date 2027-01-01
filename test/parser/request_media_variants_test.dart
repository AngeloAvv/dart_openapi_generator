import 'package:dart_openapi_generator/src/model/media_type.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';

void main() {
  group('requestMediaTypeSuffixes', () {
    test('names every media type but the primary', () {
      expect(
        requestMediaTypeSuffixes([
          'application/json',
          'multipart/form-data',
          'application/x-www-form-urlencoded',
          'application/octet-stream',
          'application/vnd.api+json',
          'image/*',
          '*/*',
        ], 'application/json'),
        {
          'multipart/form-data': 'Multipart',
          'application/x-www-form-urlencoded': 'Form',
          'application/octet-stream': 'OctetStream',
          'application/vnd.api+json': 'VndApiJson',
          'image/*': 'Image',
          '*/*': 'Any',
        },
      );
    });

    test('numbers a suffix shared by several media types', () {
      expect(
        requestMediaTypeSuffixes([
          'application/json',
          'text/xml; charset=utf-8',
          'application/xml',
        ], 'application/json'),
        {'text/xml; charset=utf-8': 'Xml', 'application/xml': 'Xml2'},
      );
    });

    test('a single media type has no alternative', () {
      expect(
        requestMediaTypeSuffixes(['application/json'], 'application/json'),
        isEmpty,
      );
    });
  });

  group('generated methods', () {
    late Map<String, String> files;
    late String items;
    setUpAll(() async {
      files = (await generateFixture('request_media_variants.yaml')).files;
      items =
          files.entries.firstWhere((e) => e.key.contains('items_api')).value;
    });

    test('the preferred media type keeps the plain name', () {
      final source = methodSource(items, 'createItem');
      expect(source, contains('Item body'));
      final request = requestSource(items, 'createItem');
      expect(source, isNot(contains('ApiMultipartBody')));
      expect(request, isNot(contains('ApiMultipartBody')));
    });

    test('each other media type gets a suffixed, typed variant', () {
      expect(
        methodSource(items, 'createItemMultipart'),
        contains('ItemUpload body'),
      );
      expect(
        requestSource(items, 'createItemMultipart'),
        contains('ApiMultipartBody'),
      );
      expect(methodSource(items, 'createItemForm'), contains('Item body'));
      expect(requestSource(items, 'createItemForm'), contains('ApiFormBody('));
      expect(
        methodSource(items, 'createItemOctetStream'),
        contains('application/octet-stream'),
      );
    });

    test('variants return the operation response', () {
      for (final name in [
        'createItem',
        'createItemMultipart',
        'createItemForm',
        'createItemOctetStream',
      ]) {
        expect(methodSource(items, name), contains('Future<Item>'));
      }
    });

    test('inline schemas get a model per media type', () {
      expect(files.keys, contains(contains('create_note_request.dart')));
      expect(files.keys, contains(contains('create_note_form_request.dart')));
      expect(
        methodSource(items, 'createNoteForm'),
        contains('CreateNoteFormRequest? body'),
      );
    });

    test('the file model of a multipart variant is not a JSON model', () {
      // ItemUpload is only used as a multipart body: it holds a MultipartFile.
      final upload =
          files.entries
              .firstWhere((e) => e.key.endsWith('item_upload.dart'))
              .value;
      expect(upload, contains('MultipartFile'));
    });
  });
}

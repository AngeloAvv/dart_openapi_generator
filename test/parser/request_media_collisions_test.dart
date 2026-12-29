import 'package:test/test.dart';

import '../support/fixtures.dart';

void main() {
  group('request media variants next to other operations', () {
    late Map<String, String> files;
    late String notes;
    late String other;
    late String items;
    setUpAll(() async {
      files = (await generateFixture('request_media_collisions.yaml')).files;
      String api(String name) =>
          files.entries.firstWhere((e) => e.key.contains(name)).value;
      notes = api('notes_api');
      other = api('other_api');
      items = api('items_api');
    });

    String model(String file) =>
        files.entries.firstWhere((e) => e.key.endsWith(file)).value;

    test('a variant model never takes the name of another body', () {
      // `createNote` + `Form` and `createNoteForm` both read
      // `CreateNoteFormRequest`: each keeps the fields of its own body.
      expect(methodSource(other, 'createNoteForm'), contains('body'));
      expect(model('create_note_form_request.dart'), contains('body'));
      expect(model('create_note_form_request.dart'), isNot(contains('title')));
      final variant = methodSource(notes, 'createNoteForm2');
      expect(variant, contains('CreateNoteForm2Request'));
      expect(model('create_note_form2_request.dart'), contains('title'));
    });

    test('a variant method never takes the name of a later operation', () {
      // `createItemMultipart` is an operation of the spec: it keeps its name
      // and its endpoint, the variant is numbered.
      expect(
        requestSource(items, 'createItemMultipart'),
        contains("'/items/multipart'"),
      );
      expect(
        requestSource(items, 'createItemMultipart2'),
        contains("'/items'"),
      );
    });

    test('an operation that sends no body has no variants', () {
      expect(notes, isNot(contains('listNotesForm')));
      expect(files.keys, isNot(contains(contains('list_notes_form'))));
    });

    test('a file model shared with JSON stays a JSON model', () {
      final upload = model('upload.dart');
      expect(upload, isNot(contains('MultipartFile')));
      final multipart = model('create_upload_multipart_request.dart');
      expect(multipart, contains('MultipartFile'));
      final uploads =
          files.entries.firstWhere((e) => e.key.contains('uploads_api')).value;
      expect(
        methodSource(uploads, 'createUploadMultipart'),
        contains('CreateUploadMultipartRequest? body'),
      );
      expect(methodSource(uploads, 'createUpload'), contains('Upload? body'));
    });

    test('a file model used by a query parameter stays a plain model', () {
      expect(model('doc.dart'), isNot(contains('MultipartFile')));
      expect(
        model('create_doc_multipart_request.dart'),
        contains('MultipartFile'),
      );
    });

    test('a file model nested in a wrapped query parameter stays plain', () {
      expect(model('pack.dart'), isNot(contains('MultipartFile')));
      expect(
        model('create_pack_multipart_request.dart'),
        contains('MultipartFile'),
      );
    });

    test(
      'a file model nested in allOf parts of a multipart body stays plain',
      () {
        expect(model('attachment.dart'), isNot(contains('MultipartFile')));
        expect(
          model('create_attachment_multipart_request.dart'),
          contains('MultipartFile'),
        );
      },
    );
  });
}

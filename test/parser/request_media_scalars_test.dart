import 'package:test/test.dart';

import '../support/fixtures.dart';

void main() {
  group('scalar and component bodies of further media types', () {
    late Map<String, String> files;
    late String counts;
    late String notes;
    setUpAll(() async {
      files = (await generateFixture('request_media_scalars.yaml')).files;
      String api(String name) =>
          files.entries.firstWhere((e) => e.key.contains(name)).value;
      counts = api('counts_api');
      notes = api('notes_api');
    });

    test('an inline scalar body is its Dart scalar', () {
      final method = methodSource(counts, 'createCountVndCountJson');
      final request = requestSource(counts, 'createCountVndCountJson');
      expect(method, contains('int? body'));
      expect(request, contains('jsonEncode(body)'));
      expect(request, isNot(contains('toJson')));
    });

    test('a scalar component body is not serialized with toJson', () {
      final method = methodSource(counts, 'createTotalVndTotalJson');
      final request = requestSource(counts, 'createTotalVndTotalJson');
      expect(method, contains('int body'));
      expect(request, contains('jsonEncode(body)'));
      expect(request, isNot(contains('toJson')));
    });

    test('an inline enum body is sent as a JSON string', () {
      final method = requestSource(counts, 'createLevelVndLevelJson');
      expect(method, contains('jsonEncode(body)'));
      expect(method, isNot(contains('toJson')));
    });

    test('an array body of scalars is a list of that scalar', () {
      final method = methodSource(counts, 'createIdsVndIdsJson');
      expect(method, contains('List<int>? body'));
      expect(method, isNot(contains('List<Map<String, dynamic>>')));
      expect(
        requestSource(counts, 'createIdsVndIdsJson'),
        isNot(contains('List<Map<String, dynamic>>')),
      );
    });

    test('an array body of scalars is sent with its JSON content type', () {
      final method = requestSource(counts, 'createIdsVndIdsJson');
      expect(method, contains('application/vnd.ids+json'));
    });

    test('a nullable date-time item is sent as an ISO-8601 string', () {
      final method = methodSource(counts, 'createStampsVndStampsJson');
      expect(method, contains('List<DateTime?>? body'));
      expect(
        requestSource(counts, 'createStampsVndStampsJson'),
        contains('toIso8601String()'),
      );
    });

    test('a nested array body is a list of lists of its scalar', () {
      final method = methodSource(counts, 'createGridVndGridJson');
      expect(method, contains('List<List<int>>? body'));
    });

    test('a variant model never takes the name of a component', () {
      final variant = methodSource(notes, 'createNoteForm2');
      expect(variant, contains('CreateNoteForm2Request'));
      final component =
          files.entries
              .firstWhere(
                (e) => e.key.endsWith('create_note_form_request.dart'),
              )
              .value;
      expect(component, contains('unrelated'));
      expect(component, isNot(contains('title')));
    });
  });
}

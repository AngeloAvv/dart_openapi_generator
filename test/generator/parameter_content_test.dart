import 'package:test/test.dart';

import '../support/fixtures.dart';

void main() {
  late Map<String, String> files;
  late List<String> warnings;

  setUpAll(() async {
    final generated = await generateFixture('content_parameters.yaml');
    files = generated.files;
    warnings = generated.warnings;
  });

  String service() =>
      files.entries.firstWhere((e) => e.key.startsWith('services/')).value;

  group('ServiceGenerator — content parameters', () {
    test('a JSON parameter is typed from its schema', () {
      final search = methodSource(service(), 'search');
      expect(search, contains('required Filter filter'));
      expect(search, contains('Filter? optionalFilter'));
      expect(search, contains('List<int>? ids'));
      expect(search, contains('DateTime? since'));
      expect(search, isNot(contains('String? filter')));
    });

    test('a JSON parameter is sent as encoded JSON', () {
      final search = requestSource(service(), 'search');
      expect(search, contains("'filter': jsonEncode(filter.toJson())"));
      expect(search, contains('jsonEncode(optionalFilter'));
      expect(search, contains('jsonEncode(since'));
      expect(search, contains('jsonEncode(ids)'));
      expect(service(), contains("import 'dart:convert';"));
    });

    test('a text parameter is sent as it is', () {
      final search = methodSource(service(), 'search');
      expect(search, contains('String? note'));
      expect(
        requestSource(service(), 'search'),
        contains("queryParameters['note'] = note"),
      );
    });

    test('an unsupported media type is reported and sent as a string', () {
      final search = methodSource(service(), 'search');
      expect(search, contains('String? blob'));
      expect(
        warnings.where((w) => w.contains('blob') && w.contains('octet-stream')),
        isNotEmpty,
      );
    });

    test('path and header parameters are encoded too', () {
      final getItem = methodSource(service(), 'getItem');
      expect(getItem, contains('Filter selector'));
      final request = requestSource(service(), 'getItem');
      expect(request, contains('Uri.encodeComponent(jsonEncode(selector'));
      expect(getItem, contains('Filter? xFilter'));
      expect(request, contains('jsonEncode(xFilter'));
    });
  });
}

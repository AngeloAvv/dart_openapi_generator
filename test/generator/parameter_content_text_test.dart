import 'package:test/test.dart';

import '../support/fixtures.dart';

void main() {
  late Map<String, String> files;

  setUpAll(() async {
    final generated = await generateFixture('content_parameters_text.yaml');
    files = generated.files;
  });

  String service(String tag) =>
      files.entries
          .firstWhere(
            (e) => e.key.startsWith('services/') && e.key.contains(tag),
          )
          .value;

  group('ServiceGenerator — content parameters as text and in paths', () {
    test('a Decimal array path parameter keeps its string literals', () {
      final source = requestSource(service('paths'), 'pathAmounts');
      expect(
        source.replaceAll(RegExp(r'\s+'), ''),
        contains("'['+amounts.map"),
      );
      expect(source, isNot(contains(r"\'")));
    });

    test('a date-time text header is sent as ISO-8601 text', () {
      final source = requestSource(service('stamps'), 'stamped');
      expect(source, contains("'X-Since': xSince.toIso8601String()"));
      expect(source, contains('xUntil?.toIso8601String()'));
    });

    test('a date text header is sent as date-only text', () {
      final source = requestSource(service('dates'), 'dated');
      expect(source, isNot(contains("'X-Day': xDay,")));
      expect(source, isNot(contains("'X-Other-Day': xOtherDay,")));
      expect(source, contains('xDay.toIso8601String().substring(0, 10)'));
      expect(source, contains('xOtherDay?.toIso8601String().substring(0, 10)'));
    });

    test('a strong-typed text header imports its type', () {
      expect(service('tags'), contains('UuidValue xRequest'));
      expect(
        service('tags'),
        contains("import 'package:uuid/uuid_value.dart';"),
      );
    });
  });
}

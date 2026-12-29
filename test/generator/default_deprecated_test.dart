import 'package:dart_openapi_generator/src/generator/code_builder_helpers.dart';
import 'package:code_builder/code_builder.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';

final _emitter = DartEmitter();

void main() {
  late Map<String, String> files;
  late List<String> warnings;

  setUpAll(() async {
    final generated = await generateFixture('defaults_deprecated.yaml');
    files = generated.files;
    warnings = generated.warnings;
  });

  test('a property with a constant default is not nullable', () {
    final settings = files['models/settings.dart']!;
    expect(settings, contains('final int pageSize;'));
    expect(settings, contains('this.pageSize = 20,'));
    expect(settings, contains('this.ratio = 5.0,'));
    expect(settings, contains('this.exact = 5,'));
    expect(settings, contains('this.priority = Priority.high,'));
    expect(settings, contains("this.names = const ['a', 'b'],"));
    expect(settings, contains('final String? nickname;'));
    expect(settings, contains("this.nickname = 'anon',"));
  });

  test('a default which is no constant leaves the field nullable', () {
    final settings = files['models/settings.dart']!;
    expect(settings, contains('final DateTime? since;'));
    expect(settings, contains('final Range? range;'));
    expect(settings, contains('this.since,'));
    expect(settings, contains('required this.mustHave,'));
    expect(settings, contains('this.secret,'));
    expect(warnings.where((w) => w.startsWith('The default of ')), [
      startsWith('The default of "Settings.wrong"'),
    ]);
  });

  test('deprecations are annotated', () {
    final service = files['services/default_api.dart']!;
    expect(service, contains("@Deprecated('List the items.')"));
    expect(
      service,
      contains("@Deprecated('Use `limit` instead.') bool? flag,"),
    );
    expect(files['models/old_color.dart'], contains('@Deprecated('));
    expect(files['models/old_name.dart'], contains('@Deprecated('));
    expect(files['models/old_union.dart'], contains('sealed class OldUnion'));
    expect(
      files['models/settings.dart'],
      contains("@Deprecated('Gone.')\n  final String? old;"),
    );
    // Every method of an operation with several request bodies.
    expect(
      RegExp(
        r"@Deprecated\('Deprecated in the API specification\.'\)\n"
        r'  Future<void> sendForm',
      ).allMatches(service),
      hasLength(2),
    );
  });

  test('the message is the first paragraph on one line', () {
    String message(String? description, {String? summary}) =>
        '${deprecatedAnnotation(description, summary: summary).accept(_emitter)}';
    expect(
      message("Don't\r\n  pay \$1.\r\n \r\nMore."),
      r"Deprecated('Don\'t pay \$1.')",
    );
    expect(message('  ', summary: 'Old.'), "Deprecated('Old.')");
    expect(message(null), "Deprecated('Deprecated in the API specification.')");
  });
}

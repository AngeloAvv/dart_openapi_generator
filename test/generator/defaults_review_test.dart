import 'package:test/test.dart';

import '../support/fixtures.dart';

void main() {
  late Map<String, String> files;
  late String service;
  late String holder;

  setUpAll(() async {
    files = (await generateFixture('defaults_review/openapi.yaml')).files;
    service = files['services/default_api.dart']!;
    holder = files['models/holder.dart']!;
  });

  String model(String name) =>
      files.entries
          .singleWhere((e) => e.value.contains(RegExp('(class|enum) $name\\b')))
          .value;

  test('a parameter typed after an anonymous allOf takes its default', () {
    expect(service, contains('int? wrapped = 3,'));
    expect(service, contains('List<int>? wrappedList = const [1],'));
    expect(service, isNot(contains('wrappedObject = ')));
  });

  test('map defaults keep the number type the map decodes to', () {
    expect(holder, contains("this.counts = const {'a': 9007199254740993},"));
    expect(holder, contains("'a': [1, 1.5]"));
    expect(holder, contains("'a': {'b': 2}"));
    expect(holder, contains("this.doubles = const {'a': 2.0},"));
    expect(holder, contains('this.plain = const [2.0],'));
    expect(
      service,
      contains(
        "Map<String, dynamic>? weights = const {'a': 9007199254740993},",
      ),
    );
  });

  test('a deprecated property is explained by itself or its type', () {
    String annotation(String field) =>
        RegExp(
          '(@Deprecated\\([^\n]*)\n  final [^\n]* $field;',
        ).firstMatch(holder)![1]!;
    expect(annotation('byType'), "@Deprecated('Retired type.')");
    expect(annotation('byWrapper'), "@Deprecated('Retired type.')");
    expect(
      annotation('bySelf'),
      "@Deprecated('Deprecated in the API specification.')",
    );
    expect(annotation('own'), "@Deprecated('Own reason.')");
  });

  test('a deprecated parameter is explained by itself or its type', () {
    expect(service, contains("@Deprecated('Retired type.') String? byType,"));
    expect(
      service,
      contains(
        "@Deprecated('Deprecated in the API specification.') String? bySelf,",
      ),
    );
    expect(service, contains("@Deprecated('Own reason.') String? own,"));
    expect(service, isNot(contains('/// - [byType]')));
  });

  test('a content parameter sent as a String keeps its default', () {
    expect(service, contains("String? text = 'hello',"));
  });

  test('schemas of other files are deprecated too', () {
    expect(
      model('External'),
      contains("@Deprecated('External is gone.')\nfinal class External"),
    );
    expect(model('Imported'), contains('@Deprecated('));
    expect(model('Deep'), contains("specification.')\nenum Deep"));
  });

  test('an explicit null default hides the inherited one', () {
    expect(model('Child'), contains('final int? x;'));
    expect(model('Child'), isNot(contains('this.x = ')));
    // A nearer declaration wins over an inherited null.
    expect(model('Child'), contains('this.y = 5,'));
    expect(model('Child'), contains('this.z = 1,'));
    expect(model('Sibling'), isNot(contains('this.z = ')));
  });
}

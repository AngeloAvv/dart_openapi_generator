import 'package:test/test.dart';

import '../support/fixtures.dart';

void main() {
  late Map<String, String> files;

  setUpAll(() async {
    files = (await generateFixture('enum_types.yaml')).files;
  });

  String source(String name) =>
      files.entries
          .firstWhere((e) => e.key.endsWith('/$name') || e.key == name)
          .value;

  test('an integer enum without a type decodes and encodes ints', () {
    final priority = source('priority.dart');
    expect(priority, contains('static Priority fromJson(int v)'));
    expect(priority, contains('1 => Priority.enum1'));
    expect(priority, contains('int toJson()'));
    expect(priority, isNot(contains("'1'")));
  });

  test('a nullable integer enum has no null constant', () {
    final level = source('level.dart');
    expect(level, contains('static Level fromJson(int v)'));
    expect(level, isNot(contains('null_')));
    expect(source('task.dart'), contains('final Level? level'));
  });

  test('a null member does not make a typed enum nullable', () {
    expect(source('task.dart'), contains('final TaskRank rank'));
  });

  test('null-only responses return void and import no model', () {
    final service = source('default_api.dart');
    expect(service, contains('Future<void> getNothing('));
    expect(service, contains('Future<void> getNil('));
    expect(service, isNot(contains('nothing.dart')));
    expect(service, isNot(contains('nil.dart')));
  });

  test(
    'null-only request bodies take no body parameter and import no model',
    () {
      final service = source('default_api.dart');
      expect(service, contains('Future<void> clearNothing('));
      expect(service, contains('Future<void> resetNil('));
      expect(service, isNot(contains('Nothing body')));
      expect(service, isNot(contains('Nil body')));
      expect(service, isNot(contains('body.toJson')));
      expect(service, contains('ApiJsonBody(null,'));
    },
  );

  test('a boolean enum uses bool literals', () {
    final flag = source('flag.dart');
    expect(flag, contains('static Flag fromJson(bool v)'));
    expect(flag, contains('bool toJson()'));
  });

  test('a number enum decodes through num', () {
    expect(source('ratio.dart'), contains('static Ratio fromJson(double v)'));
    expect(
      source('task.dart'),
      contains('(json[\'ratio\'] as num).toDouble()'),
    );
  });

  test('a mixed-type enum fails the build', () async {
    await expectLater(
      generateFixture('enum_mixed_types.yaml'),
      throwsA(predicate((e) => e.toString().contains('Mixed'))),
    );
  });
}

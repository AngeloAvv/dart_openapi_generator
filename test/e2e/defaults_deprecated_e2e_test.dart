import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// Compiles, analyzes and runs the code generated from
/// `defaults_deprecated.yaml` (see `driver/defaults_deprecated_driver.dart`).
void main() {
  late Map<String, String> files;
  late Map<Object?, Object?> results;

  setUpAll(() async {
    files = (await generateFixture('defaults_deprecated.yaml')).files;
    results =
        jsonDecode(
              await runGeneratedDriver(files, 'defaults_deprecated_driver.dart')
                  as String,
            )
            as Map;
  });

  test(
    'the generated code analyzes without deprecation or null diagnostics',
    () async {
      // Inside the package, so that its imports resolve.
      final dir = await Directory('.dart_tool').createTemp('analyze_generated');
      addTearDown(() => dir.delete(recursive: true));
      for (final MapEntry(:key, :value) in files.entries) {
        File(p.join(dir.path, 'lib', key))
          ..createSync(recursive: true)
          ..writeAsStringSync(value);
      }
      File(p.join(dir.path, 'analysis_options.yaml')).writeAsStringSync('''
include: package:lints/recommended.yaml
linter:
  rules:
    - deprecated_member_use_from_same_package
''');
      final result = await Process.run(Platform.resolvedExecutable, [
        'analyze',
        dir.path,
      ]);
      final output = '${result.stdout}${result.stderr}';
      expect(output, isNot(contains('error - ')));
      expect(output, isNot(contains('deprecated_member_use')));
      expect(output, isNot(contains('lib/models/')));
    },
  );

  List<Map<Object?, Object?>> requests() =>
      (results['requests'] as List).cast();

  test('optional parameters send their default unless given null', () {
    final [first, second, ...] = requests();
    expect(
      Uri.splitQueryString(first['query'] as String),
      containsPair('limit', '20'),
    );
    expect(
      first['query'],
      allOf(
        contains('ratio=2.0'),
        contains('priority=normal'),
        contains('tags=a&tags=b'),
        contains('legacy=old'),
        isNot(contains('since=')),
      ),
    );
    expect(first['mode'], 'fast');
    expect(first['cookie'], 'theme=dark');
    expect(second['query'], 'q=b');
    expect(second['mode'], isNull);
    expect(second['cookie'], isNull);
  });

  test('form bodies send defaults and leave nulls out', () {
    final [_, _, json, form, optional, absent, upload, defaults] = requests();
    expect(
      json['body'],
      '{"count":4,"kind":"plain","note":"none","tags":["x","y"]}',
    );
    expect(form['body'], 'count=2&kind=plain&tags=x&tags=y');
    expect(optional['body'], form['body']);
    expect(absent['body'], '');
    expect(upload['body'], isNot(contains('name="note"')));
    expect(upload['body'], contains('name="label"'));
    expect(defaults['body'], contains('name="note"'));
    expect(defaults['body'], contains('name="priority"'));
  });

  test('a missing or null key decodes to the default', () {
    final expected = <String, Object?>{
      'enabled': true,
      'exact': 5,
      'limits': {'max': 3},
      'meta': <String, Object?>{},
      'mode': 'manual',
      'mustHave': 1,
      'names': ['a', 'b'],
      'nested': [
        [1.0, 2.5],
      ],
      'nickname': 'anon',
      'pageSize': 20,
      'priorities': ['low'],
      'priority': 'high',
      'range': {'from': 1, 'to': 10},
      'ratio': 5.0,
      'retries': 3,
      'since': '2020-01-01T00:00:00.000Z',
      'tags': <Object?>[],
      'tiny': -1.5e-7,
      'title': r'''it's $5 "quoted" ${x}\''',
      'weight': 1.0,
      'wrappedPriority': 'low',
      'wrappedWeight': 1.0,
    };
    expect(results['empty'], expected);
    // An explicit null stays one where the schema takes it, and where the
    // default is no constant.
    final nulls = results['nulls'] as Map;
    expect([nulls['nickname'], nulls['retries']], [null, null]);
    expect(
      {...nulls}..removeWhere((_, value) => value == null),
      {...expected}..removeWhere(
        (key, _) => ['nickname', 'retries', 'since', 'range'].contains(key),
      ),
    );
    expect(nulls.keys, isNot(anyElement(anyOf('since', 'range'))));
    expect(results['equal'], isTrue);
    expect(results['extended'], 9);
    expect(results['holder'], 'green');
  });

  test('a given value wins, and the constructor has the same defaults', () {
    expect(results['given'], containsPair('pageSize', 3));
    expect(results['given'], containsPair('priority', 'low'));
    expect(results['given'], containsPair('nickname', 'me'));
    expect(results['given'], containsPair('names', isEmpty));
    expect(results['serverIds'], ['none', 'abc', 'none']);
    expect(results['since'], ['2020-01-01T00:00:00.000Z', null]);
    expect(results['range'], [1, 10, null]);
    expect(results['built'], containsPair('pageSize', 20));
    expect(results['built'], isNot(contains('since')));
    expect(results['cleared'], isNull);
    expect(results['kept'], 20);
  });
}

import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixtures.dart';

/// Compiles and runs the code generated from `untyped_schemas.yaml` (see
/// `driver/untyped_driver.dart`): schemas that do not constrain the type
/// accept any JSON value.
void main() {
  late Map<String, Object?> results;
  late Map<String, String> files;
  late List<String> warnings;

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('untyped_e2e');
    addTearDown(() => dir.delete(recursive: true));

    final generated = await generateFixture('untyped_schemas.yaml');
    files = generated.files;
    warnings = generated.warnings;
    for (final MapEntry(:key, :value) in generated.files.entries) {
      File(p.join(dir.path, 'generated', key))
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
    }
    final driver = p.join(p.dirname(await fixturePath('')), 'e2e', 'driver');
    final main = File(
      p.join(driver, 'untyped_driver.dart'),
    ).copySync(p.join(dir.path, 'main.dart'));

    final port = ReceivePort();
    final errors = ReceivePort();
    await Isolate.spawnUri(
      main.uri,
      const [],
      port.sendPort,
      packageConfig: await Isolate.packageConfig,
      onError: errors.sendPort,
    );
    final message = await Future.any([
      port.first,
      errors.first.then((error) => throw StateError('Driver failed: $error')),
    ]);
    port.close();
    errors.close();
    results = Map<String, Object?>.from(message as Map);
  });

  test('an untyped property takes any JSON value and writes it back', () {
    expect(results['value int'], 3);
    expect(results['value string'], 'on');
    expect(results['value list'], [1, 'a']);
    expect(results['value map'], {'a': 1});
    expect(results['roundtrip int'], 3);
    expect(results['roundtrip map'], {'a': 1});
  });

  test('a required untyped property accepts null', () {
    expect(results['null value'], isNull);
  });

  test('title-only, not-only, described and \$ref properties pass through', () {
    expect(results['meta'], 7);
    expect(results['negated'], true);
    expect(results['described'], 'x');
    expect(results['ref'], [1]);
    expect(results['json meta'], 7);
  });

  test('untyped items and map values pass through', () {
    expect(results['list'], [1, 'a', null]);
    expect(results['attributes'], {'k': 1, 'j': 'v'});
    expect(results['json list'], [1, 'a', null]);
    expect(results['json attributes'], {'k': 1, 'j': 'v'});
  });

  test('an absent optional untyped property is omitted from toJson', () {
    expect(results['absent'], isNull);
    expect(results['absent json has meta'], isFalse);
  });

  test('a required untyped writeOnly property is sent even when null', () {
    expect(results['credentials json'], {'secret': null});
    expect(results['credentials with values json'], {
      'secret': 's',
      'hint': 'h',
    });
  });

  test('an untyped allOf alias is a pass-through value', () {
    expect(results['alias'], {'a': 1});
    expect(results['aliases'], [1, null, 'x']);
    expect(results['aliased json'], {
      'alias': {'a': 1},
      'aliases': [1, null, 'x'],
    });
    final alias =
        files.entries.firstWhere((e) => e.key.endsWith('alias.dart')).value;
    expect(alias, contains('typedef Alias = Object?;'));
  });

  test(
    'path, query and header parameters of an untyped alias pass through',
    () {
      expect(results['lookup'], 'https://api.example.com/lookup/k?filter=f t');
      final service =
          files.entries.firstWhere((e) => e.value.contains('lookup')).value;
      expect(service, isNot(contains('.toJson()')));
    },
  );

  test('an allOf beside an untyped member keeps its own properties', () {
    expect(results['box'], 4);
    expect(results['box json'], {'id': 4});
    final box =
        files.entries.firstWhere((e) => e.key.endsWith('box.dart')).value;
    expect(box, isNot(contains('typedef Box')));
  });

  test('a union branch that is an untyped alias holds the value', () {
    expect(results['either'], {'a': 1});
    expect(results['either json'], {'a': 1});
    expect(results['either string'], 's');
  });

  test('a property typed by such a union decodes a scalar', () {
    expect(results['envelope'], isTrue);
    expect(results['envelope json'], {'choice': 3, 'maybe': 's'});
  });

  test('an untyped JSON body is sent as JSON', () {
    final wire = results['wire'] as Map;
    expect(wire['string'], '"on"');
    expect(wire['optional string'], '"on"');
    expect(wire['map'], '{"a":1}');
    expect(wire['omitted'], '');
    expect(results['wire bytes'], [1, 2, 3]);
  });

  test('an untyped JSON body is sent with its JSON content type', () {
    final wire = results['wire'] as Map;
    expect(wire['list'], '[1,"a"]');
    expect(results['wire content type'], 'application/json');
  });

  test('an array of untyped items is sent as a JSON array', () {
    final wire = results['wire'] as Map;
    expect(wire['flags'], '["on",null,1]');
    expect(results['flags content type'], 'application/json');
  });

  test('a form body typed by an untyped schema is sent as it is', () {
    expect(results['form body'], 'a=1&b=x+y');
    expect(results['form content type'], contains('x-www-form-urlencoded'));
    expect(results['multipart body'], contains('name="k"'));
    expect(results['multipart body'], contains('v'));
    final service =
        files.entries
            .firstWhere((e) => e.value.contains('sendFormAlias'))
            .value;
    expect(service, isNot(contains('body.toJson()')));
  });

  test('a multipart property typed by an untyped alias is a JSON part', () {
    expect(results['upload body'], contains('name="meta"'));
    expect(results['upload body'], contains('{"a":1}'));
  });

  test('a required property typed by a union with an untyped branch', () {
    expect(results['null choice'], isTrue);
    expect(results['null choice json'], {'choice': null});
    expect(results['missing choice'], isTrue);
  });

  test('a response typed by a union with an untyped branch decodes null', () {
    expect(results['null either'], isTrue);
  });

  test('untyped query items are Object?, allOf wrapper included', () {
    final service =
        files.entries.firstWhere((e) => e.value.contains('findTags')).value;
    expect(service, contains('List<Object?>? tags'));
  });

  test('an allOf of only untyped members is untyped, without a warning', () {
    expect(results['two untyped'], 3);
    final model =
        files.entries
            .firstWhere((e) => e.key.endsWith('two_untyped.dart'))
            .value;
    expect(model, contains('typedef TwoUntyped = Object?;'));
    expect(warnings.where((w) => w.contains('TwoUntyped')), isEmpty);
  });

  test(
    'an allOf of untyped members stays an object beside object siblings',
    () {
      for (final name in ['typed box', 'closed box', 'open box', 'empty box']) {
        expect(results[name], <String, dynamic>{}, reason: name);
      }
      for (final file in ['typed_box', 'closed_box', 'open_box', 'empty_box']) {
        final model =
            files.entries.firstWhere((e) => e.key.endsWith('$file.dart')).value;
        expect(model, isNot(contains('typedef')), reason: file);
      }
    },
  );

  test('an array of untyped items is returned as it is', () {
    expect(results['things'], [
      1,
      null,
      'a',
      {'k': 1},
    ]);
    final service =
        files.entries.firstWhere((e) => e.value.contains('listThings')).value;
    expect(service, contains('Future<List<Object?>> listThings('));
  });

  test('a required untyped property must be present, null is fine', () {
    expect(results['missing required'], isTrue);
    expect(results['explicit null required'], isFalse);
    expect(results['credentials omitted'], isFalse);
  });

  test('a oneOf skips the branch whose required untyped key is missing', () {
    expect(results['choice branch'], contains('ChoiceB'));
    expect(results['choice a'], contains('ChoiceA'));
  });

  test('equality and copyWith keep working', () {
    expect(results['equal'], isTrue);
    expect(results['copyWith'], 'x');
  });

  test('an untyped body and response are Object?', () {
    final service =
        files.entries.firstWhere((e) => e.value.contains('echoAnything')).value;
    expect(service, contains('Future<Object?> echoAnything('));
    expect(service, contains('    Object body, {'));
    expect(
      service,
      contains('data: body is String ? jsonEncode(body) : body,'),
    );
    expect(service, contains('return response.data;'));
  });

  test('no model class is generated for an untyped schema', () {
    expect(files.keys.where((k) => k.endsWith('meta.dart')), isEmpty);
  });
}

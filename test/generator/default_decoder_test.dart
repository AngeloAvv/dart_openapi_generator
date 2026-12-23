@Timeout(Duration(seconds: 30))
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixtures.dart';

/// Which `default`s are applied in documents too large or too contrived for a
/// fixture. What the generated code does with them is covered by
/// `test/e2e/ref_defaults_e2e_test.dart`.
void main() {
  late Directory dir;

  setUp(() async => dir = await Directory.systemTemp.createTemp('defaults'));
  tearDown(() => dir.delete(recursive: true));

  Map<String, Object?> ref(String name, [Object? value]) => {
    r'$ref': '#/components/schemas/$name',
    if (value != null) 'default': value,
  };

  Map<String, Object?> object(Map<String, Object?> properties) => {
    'type': 'object',
    'properties': properties,
  };

  /// The `Model.property` whose default is left out of the code generated
  /// from [schemas].
  Future<Set<String>> dropped(Map<String, Object?> schemas) async {
    final file = File(p.join(dir.path, 'spec.json'));
    await file.writeAsString(
      jsonEncode({
        'openapi': '3.1.0',
        'info': {'title': 'Defaults', 'version': '1'},
        'paths': <String, Object?>{},
        'components': {'schemas': schemas},
      }),
    );
    final generated = await generateFixture(file.path);
    return {
      for (final warning in generated.warnings)
        if (RegExp('^The default of "(.*)" is not applied').firstMatch(warning)
            case final match?)
          match[1]!,
    };
  }

  test('a loop is left out whatever the order of the schemas', () async {
    final schemas = {
      'Before': object({'a': ref('A', <String, Object?>{})}),
      'A': object({
        'b': ref('B', <String, Object?>{}),
        'c': ref('C', <String, Object?>{}),
      }),
      'B': object({'a': ref('A', <String, Object?>{})}),
      'C': object({'b': ref('B', <String, Object?>{})}),
      // Stops the expansion: not a loop.
      'D': object({
        'd': ref('D', {'d': null}),
      }),
    };
    final reversed = Map.fromEntries(schemas.entries.toList().reversed);
    expect(await dropped(schemas), {'A.b', 'B.a'});
    expect(await dropped(reversed), {'A.b', 'B.a'});
  });

  test('a decimal too large to build is left out', () async {
    Map<String, Object?> amount(String value) => {
      'type': 'string',
      'format': 'decimal',
      'default': value,
    };
    expect(
      await dropped({
        'Money': {'type': 'string', 'format': 'decimal'},
        'Holder': object({
          'huge': ref('Money', '1e9223372036854775808'),
          'fine': ref('Money', '1e3'),
          'padded': ref('Money', '1e00000'),
          'inline': amount('1.5'),
        }),
      }),
      {'Holder.huge'},
    );
  });

  test('a map integer outside the int64 range is left out', () async {
    expect(
      await dropped({
        'Stats': object({
          'counts': {
            'type': 'object',
            'additionalProperties': {'type': 'integer'},
          },
        }),
        'Holder': object({
          'huge': ref('Stats', {
            'counts': {'a': 9223372036854775808.0},
          }),
          'fine': ref('Stats', {
            'counts': {'a': -9223372036854775808.0},
          }),
        }),
      }),
      {'Holder.huge'},
    );
  });

  test('variants that share their defaults are read once', () async {
    const depth = 40;
    Object? value = 'not an object';
    for (var i = 0; i < depth; i++) {
      value = {'next': value};
    }
    expect(
      await dropped({
        for (var i = 0; i < depth; i++) ...{
          'U$i': {
            'anyOf': [ref('A$i'), ref('B$i')],
          },
          for (final arm in ['A', 'B'])
            '$arm$i': object({
              'next':
                  i + 1 == depth
                      ? {'type': 'integer'}
                      : ref('U${i + 1}', <String, Object?>{}),
            }),
        },
        'Holder': object({
          'deep': ref('U0', <String, Object?>{}),
          // Every variant fails at the last level.
          'bad': ref('U0', value),
        }),
      }),
      {'Holder.bad'},
    );
  });

  test('a default that expands into too many objects is left out', () async {
    // Two defaults per object: 2^n objects from the n-th to last.
    const depth = 40;
    final result = await dropped({
      for (var i = 0; i < depth; i++)
        'N$i': object({
          for (final side in ['left', 'right'])
            side:
                i + 1 == depth
                    ? {'type': 'integer'}
                    : ref('N${i + 1}', <String, Object?>{}),
        }),
    });
    // Leaving one level out also bounds the levels above it.
    expect(result, {
      for (final level in [0, 13, 26]) ...{'N$level.left', 'N$level.right'},
    });
  });
}

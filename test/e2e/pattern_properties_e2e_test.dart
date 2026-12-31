import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

void main() {
  test('patternProperties are typed maps that round-trip', () async {
    final generated = await generateFixture('pattern_properties.yaml');
    expect(
      await runGeneratedDriver(
        generated.files,
        'pattern_properties_driver.dart',
      ),
      [
        {
          'labels': {'x-a': 'one'},
          'closed': {'x-a': 'one', 'y-a': 'a'},
          'optional': {'x-a': 'one', 'y-a': null},
          'numbers': {'i-a': 1, 'other': 1.5},
          'items': {
            'a/1': {'id': 1},
          },
          'mixed': {
            'd-a': '2026-01-02T00:00:00.000Z',
            'i-a': {'id': 2},
            'other': 3,
          },
          'inline': {
            'x-a': {'size': 4},
          },
          'anything': {
            'x-a': 'one',
            'y-a': [1],
          },
        },
        {'id': 1, 'x-a': 'one'},
        {'id': 1, 'x-a': true},
        {'s-a': 'one', 'n-b': 1},
        {'id': 1, 'x-a': 'one', 'n-b': 1},
        {
          'item': {'id': 1, 'x-a': 'one'},
          'precise': {'d-a': 1.5, 'n-b': 9007199254740993},
          'doubleOrEnum': {'d-a': 1.5, 'e-b': 9007199254740993},
          'enumOrDouble': {'d-a': 1.5, 'e-b': 9007199254740993},
          'doubleOrEnumLists': {
            'd-a': [1.5],
            'e-b': [9007199254740993],
          },
          'enumOrDoubleLists': {
            'd-a': [1.5],
            'e-b': [9007199254740993],
          },
          'doubleObjects': {
            'd-a': {
              'sizes': {'a': 1.5},
            },
            'n-b': {
              'sizes': {'b': 9007199254740993},
            },
          },
          'numberObjects': {
            'd-a': {
              'sizes': {'a': 1.5},
            },
            'n-b': {
              'sizes': {'b': 9007199254740993},
            },
          },
          'doubleLists': {
            'd-a': [1.5],
            'n-b': [9007199254740993],
          },
          'numberLists': {
            'd-a': [1.5],
            'n-b': [9007199254740993],
          },
          'amounts': {'i-a': 1, 'd-b': 2.5},
        },
        ['9007199254740993'],
        true,
        {'kind': 'Dog', 's-a': 'one', 'n-b': 1},
      ],
    );
  });
}

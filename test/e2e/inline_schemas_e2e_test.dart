import 'dart:convert';

import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// Compiles and runs the code generated from `inline_schemas.yaml`: objects
/// and unions declared inline have classes that round-trip the JSON.
void main() {
  const order = {
    'clash': {'own': 'o'},
    'composed': {'extra': 'e', 'id': 'i'},
    'extended': {'id': 'e', 'n': 1},
    'entries': [
      {'id': 'a', 'n': 2},
    ],
    'lookup': {
      'key': {'id': 'm', 'n': 3},
    },
    'original': {'id': 'o'},
    'free': {'any': 1},
    'grid': [
      [
        {'x': 1},
      ],
    ],
    'limits': {'max': 10, 'min': 'none'},
    'lines': [
      {'sku': 's'},
    ],
    'nested': {
      'a': 'x',
      'deeper': {'b': 1},
      'state': 'open',
    },
    'nullBases': [
      {'id': 'b'},
      null,
    ],
    'payment': {
      'bank': {'name': 'n'},
      'iban': 'IT',
    },
    'plainMap': {'k': 'v'},
    'stock': {
      's': {'count': 4},
    },
    'tags': [
      'blue',
      {'id': 't'},
    ],
  };
  const node = {
    'either': {'name': 'c'},
    'extended': {'extra': 'e', 'name': 'd'},
    'link': {
      'to': {'name': 'b'},
    },
    'name': 'a',
  };

  const mixed = {
    'nested': {
      'extra': 'e',
      'values': ['v'],
    },
    'values': [
      {
        'a': 'x',
        'b': {'c': 1},
      },
      {'d': 'y'},
      2,
      's',
    ],
  };

  late Map<Object?, Object?> results;

  setUpAll(() async {
    final generated = await generateFixture('inline_schemas.yaml');
    results =
        await runGeneratedDriver(
              generated.files,
              'inline_schemas_driver.dart',
              args: [
                jsonEncode([order, node, mixed]),
              ],
            )
            as Map;
  });

  test('the JSON of inline schemas round-trips', () {
    expect(jsonDecode(results['order'] as String), order);
    expect(jsonDecode(results['node'] as String), node);
  });

  test('inline schemas have the members of component models', () {
    expect(results['equal'], isTrue);
    expect(results['copy'], 'z');
    expect(results['deeper'], 1);
    expect(results['state'], isTrue);
    expect(results['composed'], ['i', 'e']);
  });

  test('items, map values and unions are typed', () {
    expect(results['extras'], [1, 2, 3, 'o']);
    expect(results['sku'], 's');
    expect(results['stock'], 4);
    expect(results['payment'], isTrue);
    expect(results['tags'], ['blue', 'base t']);
  });

  test('branches that are compositions or unions are typed', () {
    expect(jsonDecode(results['mixed'] as String), mixed);
    expect(results['branches'], [
      ['x', 1],
      'y',
      2,
      's',
    ]);
    expect(results['nested'], ['e', 1]);
  });

  test('a oneOf of a reference and null is a nullable reference', () {
    expect(results['nullBase'], isNull);
    expect(results['nullBases'], ['b', null]);
  });

  test('an inline schema can refer back to its component', () {
    expect(results['either'], isTrue);
    expect(results['extended'], 'd');
  });

  test('an inline object can refer back to a union with scalars', () {
    expect(results['forest'], [
      {
        'kids': ['leaf', <Object?>[]],
      },
    ]);
    expect(results['chain'], {
      'link': {
        'next': {'next': 'end'},
      },
    });
  });

  test('bodies use the classes of their inline schemas', () {
    expect(results['sent'], [
      {'sku': 's'},
    ]);
    expect(results['created'], [2, 'r']);
    expect(results['available'], 3);
  });
}

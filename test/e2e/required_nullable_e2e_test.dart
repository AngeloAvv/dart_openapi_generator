import 'dart:convert';

import 'package:test/test.dart';

import '../support/e2e.dart';

/// Compiles and runs the code generated from `required_nullable.yaml` (see
/// `driver/required_nullable_driver.dart`).
void main() {
  late Map<String, Object?> results;
  late List<Object?> bodies;

  setUpAll(() async {
    final message = await runDriver('required_nullable_driver.dart', const [
      DriverFixture('required_nullable.yaml', 'generated'),
    ]);
    results = Map<String, Object?>.from(message as Map);
    bodies = results['bodies'] as List;
  });

  test('a required nullable property is written as null, an optional one is '
      'not, nor is a readOnly one', () {
    final expected = {
      'address': null,
      'born': null,
      'extra': null,
      'phone': null,
      'pin': null,
      'secret': 's',
    };
    expect(results['built'], expected);
    expect(jsonDecode(bodies[0] as String), expected);
    expect(results['set'], {
      'address': {'city': 'Rome', 'zip': null},
      'born': '2026-01-01T00:00:00.000Z',
      'extra': 1,
      'note': 'n',
      'phone': '1',
      'pin': '2',
      'secret': 's',
    });
  });

  test(
    'a required writeOnly property never sends a null its schema forbids',
    () {
      expect(results['decoded'], {
        'address': null,
        'born': null,
        'extra': null,
        'phone': null,
        'pin': null,
      });
    },
  );

  test('required may come from another member of an allOf', () {
    expect(results['composed'], {'nick': null});
  });

  test('a recursive reference that takes null is written as null', () {
    expect(results['node'], {'next': null});
    expect(results['nullable node'], {'next': null});
  });

  test('a url-encoded body leaves out null fields, nested ones too', () {
    expect(bodies[1], 'name=Ada');
    expect(
      Uri.decodeQueryComponent(bodies[2] as String),
      'card[address][city]=Rome&tags=a,b',
    );
    expect(bodies[3], isEmpty);
  });

  test('a multipart body leaves out a null field, not one of a JSON part', () {
    final body = bodies[4] as String;
    expect(body, isNot(contains('name="phone"')));
    expect(body, contains('{"city":"Rome","zip":null}'));
  });

  test('an object in a query leaves out null fields at any depth', () {
    expect(results['queries'], [
      'deep[address][city]=Rome',
      'address[city]=Rome',
      'list[0][city]=Rome',
      'pick[address][city]=Rome',
      'address[city]=Rome&tag=t',
    ]);
  });

  test('an object sent as text leaves out nested null fields', () {
    expect(results['path'], '/reserved/address,{city: Rome}');
    expect(results['header'], 'address,{city: Rome}');
    expect(results['cookie'], 'address={city: Rome}');
    expect(results['reserved'], [
      'csv=address,{city: Rome}',
      'deep[address]={city: Rome}',
      'list={city: Rome}',
      'address={city: Rome}&tag=t',
      'pick[address]={city: Rome}',
    ]);
  });

  test('a url-encoded body leaves out the nulls of additional properties', () {
    final extras = [
      for (final body in results['extras'] as List)
        Uri.decodeQueryComponent(body as String),
    ];
    expect(extras, everyElement(contains('home[city]=Rome')));
    expect(extras, everyElement(isNot(contains('zip'))));
  });

  test('a map given to a union leaves out nested null fields', () {
    expect(results['map unions'], [
      'deep[home][city]=Rome',
      'reserved[home]={city: Rome}',
    ]);
  });

  test('a url-encoded body leaves out the nulls of a subtype', () {
    final pets = [
      for (final body in results['pets'] as List)
        Uri.decodeQueryComponent(body as String),
    ];
    expect(pets, ['pet[kind]=cat', 'pet[kind]=cat']);
  });

  test(
    'a url-encoded body leaves out the nulls of maps and untyped values',
    () {
      final maps = [
        for (final body in results['maps'] as List)
          Uri.decodeQueryComponent(body as String),
      ];
      expect(maps, [
        'typed[l]=v',
        'untyped[l]=v',
        'open[l]=v',
        'free[l]=v',
        'l=v&name=Ada',
        'payload[city]=Rome',
        'l=v',
      ]);
    },
  );

  test('an untyped parameter leaves out nested null fields', () {
    expect(results['untyped'], [
      'any[city]=Rome',
      'items[0][city]=Rome',
      'reserved={city: Rome}',
      'reserved=1&any=a',
      'union[city]=Rome',
      'named[city]=Rome',
      'reservedUnion={city: Rome}',
      '',
    ]);
    expect(results['untyped header'], '{city: Rome}');
  });
}

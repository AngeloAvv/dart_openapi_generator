// Driver of test/e2e/untyped_schemas_e2e_test.dart. Not analyzed in place: the
// test copies it next to the code generated from `untyped_schemas.yaml`, then
// runs it in its own isolate.
import 'dart:isolate';

import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final results = <String, Object?>{};

  for (final (key, value) in <(String, Object?)>[
    ('int', 3),
    ('string', 'on'),
    ('list', [1, 'a']),
    ('map', {'a': 1}),
  ]) {
    final setting = Setting.fromJson({'value': value});
    results['value $key'] = setting.value;
    results['roundtrip $key'] = setting.toJson()['value'];
  }

  final full = Setting.fromJson({
    'value': null,
    'meta': 7,
    'negated': true,
    'described': 'x',
    'ref': [1],
    'list': [1, 'a', null],
    'attributes': {'k': 1, 'j': 'v'},
  });
  results['null value'] = full.value;
  results['meta'] = full.meta;
  results['negated'] = full.negated;
  results['described'] = full.described;
  results['ref'] = full.ref;
  results['list'] = List<Object?>.of(full.list!);
  results['attributes'] = Map<String, Object?>.of(full.attributes!);

  final json = full.toJson();
  results['json meta'] = json['meta'];
  results['json list'] = List<Object?>.of(json['list'] as List);
  results['json attributes'] = json['attributes'];

  results['absent'] = Setting.fromJson({}).meta;
  results['absent json has meta'] = Setting.fromJson(
    {},
  ).toJson().containsKey('meta');
  results['equal'] =
      Setting.fromJson({'value': 1}) == Setting.fromJson({'value': 1});
  results['copyWith'] =
      Setting.fromJson({'value': 1}).copyWith(value: 'x').value;

  port.send(results);
}

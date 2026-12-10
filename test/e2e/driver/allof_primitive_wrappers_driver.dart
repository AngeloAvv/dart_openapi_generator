// Driver of test/e2e/allof_primitive_wrappers_e2e_test.dart. Not analyzed in
// place: the test copies it next to the code generated from
// `allof_primitive_wrappers.yaml`, then runs it in its own isolate. It
// round-trips properties whose schema is an `allOf` around a primitive
// component or around a union with a non-object branch.
import 'dart:isolate';

import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final results = <String, Object?>{};

  final json = {
    'name': 'ada',
    'alias2': 'bob',
    'maybeName': null,
    'names': ['cy', 'di'],
    'stamp': '2026-01-02T03:04:05.000Z',
    'stamps': ['2026-01-02T03:04:05.000Z'],
    'shape': 'square',
    'maybeShape': {'radius': 2.5},
  };
  final holder = Holder.fromJson(json);
  results['name'] = holder.name;
  results['alias2'] = holder.alias2;
  results['maybeName'] = holder.maybeName;
  results['names'] = holder.names;
  results['stamp'] = holder.stamp?.toUtc().toIso8601String();
  results['shape'] = switch (holder.shape) {
    ShapeString(:final value) => 'string:$value',
    Circle(:final radius) => 'circle:$radius',
    null => 'null',
  };
  results['maybeShape'] = switch (holder.maybeShape) {
    ShapeString(:final value) => 'string:$value',
    Circle(:final radius) => 'circle:$radius',
    null => 'null',
  };
  results['holder json'] = holder.toJson();

  final stamps = StampMap.fromJson({
    'additionalProperties': {'start': '2026-01-02T03:04:05.000Z'},
  });
  results['stamp map json'] = stamps.toJson();

  port.send(results);
}

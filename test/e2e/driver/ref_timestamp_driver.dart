// Driver of test/e2e/ref_siblings_e2e_test.dart, run next to the code generated
// from `issue_38_timestamp.json` with `date_time_converter: timestamp`.
import 'dart:isolate';

import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final empty = Event.fromJson({});
  port.send({
    'history': empty.history?.single.toUtc().day,
    'named': empty.named?.additionalProperties['a']?.toUtc().day,
    'slot': empty.slot?.at?.toUtc().day,
    'counted': empty.counted.runtimeType.toString(),
    'countedAt': empty.counted?.toJson(),
    'sentCount': Event.fromJson({'counted': 5}).counted?.toJson(),
    'counts': empty.counts,
    'sentCounts':
        Event.fromJson({
          'counts': [5],
        }).counts?.map((e) => e.toJson()).toList(),
    'fallback': empty.fallback?.toJson(),
    'whensFirst': empty.whensFirst?.map((e) => e.toJson()).toList(),
    'flags': empty.flags?.map((e) => e.toJson()).toList(),
    'never': empty.never?.toJson(),
    'node': Event.fromJson({'node': <String, dynamic>{}}).node?.child,
    'leafNext':
        Event.fromJson({'leaf': <String, dynamic>{}}).leaf?.next != null,
    'chain': Event.fromJson({'chain': <String, dynamic>{}}).chain?.next,
    'pong': empty.pong?.a?.b != null,
    'shape': (empty.shape?.toJson())?['at'],
    'arrays': empty.arrays?.toJson(),
    'tagged': empty.tagged?.toJson(),
    'aliased': empty.aliased?.toUtc().day,
    'aliasedList': empty.aliasedList?.single.toUtc().day,
    'either': empty.either?.toJson(),
    'labelled': empty.labelled?.label,
    'missing': Event.fromJson({}).startsAt?.toUtc().toIso8601String(),
    'null': Event.fromJson({'startsAt': null}).startsAt?.toIso8601String(),
    'sent': Event.fromJson({'startsAt': 0}).startsAt?.toUtc().toIso8601String(),
  });
}

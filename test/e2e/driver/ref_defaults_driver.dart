// Driver of test/e2e/ref_defaults_e2e_test.dart, run next to the code generated
// from `ref_defaults.json` with either `date_time_converter`.
import 'dart:isolate';

import 'generated/generated.dart';

/// [value] with its type, so that the variant of a union shows; date-times are
/// the same text whatever the converter.
Object? describe(Object? value) => switch (value) {
  null || num() || bool() || String() => value,
  DateTime() => value.toUtc().toIso8601String(),
  List() => value.map(describe).toList(),
  Map() => value.map((k, v) => MapEntry(k, describe(v))),
  Slot() => ['Slot', describe(value.at)],
  RowsItem() => ['RowsItem', describe(value.at)],
  Tagged() => ['Tagged', value.kind, describe(value.at)],
  InnerWhen() => ['InnerWhen', describe(value.value)],
  CountOrWhenWhen() => ['CountOrWhenWhen', describe(value.value)],
  CountOrWhenInt() => ['CountOrWhenInt', value.value],
  Ping() => ['Ping', describe(value.pong)],
  Pong() => ['Pong', value.name, describe(value.ping)],
  Recursive() => ['Recursive', describe(value.next)],
  Broken() => ['Broken', describe(value.again)],
  Color() => value.name,
  Safe() => 'Safe',
  OuterInt() => ['OuterInt', value.value],
  _ => '$value',
};

Future<void> main(List<String> args, SendPort port) async {
  final holder = Holder.fromJson({});
  final tree = Tree.fromJson({});
  final upload = Upload.fromJson({});
  port.send({
    'count': describe(holder.count),
    'countText': describe(holder.countText),
    'countFraction': describe(holder.countFraction),
    'counts': describe(holder.counts),
    'countsNull': describe(holder.countsNull),
    'countsText': describe(holder.countsText),
    'countsObject': describe(holder.countsObject),
    'color': describe(holder.color),
    'colorUnknown': describe(holder.colorUnknown),
    'day': describe(holder.day),
    'dayText': describe(holder.dayText),
    'money': describe(holder.money),
    'moneyText': describe(holder.moneyText),
    'instant': describe(holder.instant),
    'whenText': describe(holder.whenText),
    'slot': describe(holder.slot),
    'slotText': describe(holder.slotText),
    'slotList': describe(holder.slotList),
    'tagged': describe(holder.tagged),
    'taggedIncomplete': describe(holder.taggedIncomplete),
    'rows': describe(holder.rows),
    'rowsText': describe(holder.rowsText),
    'inner': describe(holder.inner),
    'outer': describe(holder.outer),
    'outerCount': describe(holder.outerCount),
    'countOrWhen': describe(holder.countOrWhen),
    'countsOrWhens': describe(holder.countsOrWhens),
    'countsOrWhensCount': describe(holder.countsOrWhensCount),
    'shape': describe(holder.shape),
    'shapeTagged': describe(holder.shapeTagged),
    'shapeText': describe(holder.shapeText),
    'pet': describe(holder.pet),
    'petUnknown': describe(holder.petUnknown),
    'petUntagged': describe(holder.petUntagged),
    'safeFirst': describe(holder.safeFirst),
    'ping': describe(holder.ping),
    'broken': describe(holder.broken),
    'selfish': describe(holder.selfish),
    'tree.label': tree.label?.toJson(),
    'tree.tag': tree.tag?.toJson(),
    'upload.file': upload.file,
    'upload.note': describe(upload.note),
    'pong': describe(Pong.fromJson({})),
  });
}

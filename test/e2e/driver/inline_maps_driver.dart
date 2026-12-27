import 'dart:isolate';

import 'generated/generated.dart';

void main(List<String> args, SendPort port) {
  final config = Config.fromJson({
    'labels': {'region': 'eu'},
    'limits': {'max': 10},
    'dates': [
      {
        'batch': {'start': '2026-01-02T00:00:00.000Z'},
      },
    ],
    'items': {
      'a': {'id': 1},
    },
    'groups': {
      'g': {
        'b': {'id': 2},
      },
    },
    'history': [
      {
        'c': {'id': 3},
      },
    ],
  });
  final Map<String, String> labels = config.labels!;
  final Map<String, int> limits = config.limits!;
  final List<Map<String, Map<String, DateTime>>> dates = config.dates!;
  final Map<String, Item> items = config.items!;
  final Map<String, Map<String, Item>> groups = config.groups!;
  final List<Map<String, Item>> history = config.history!;
  port.send([
    Settings.fromJson({"theme": "dark"}).toJson(),
    Closed.fromJson({"theme": "dark"}).toJson(),
    OpenMerge.fromJson({"theme": "dark"}).toJson(),
    ClosedMerge.fromJson({"theme": "dark"}).toJson(),
    labels['region'],
    limits['max'],
    dates.single['batch']!['start']!.year,
    items['a']!.id,
    groups['g']!['b']!.id,
    history.single['c']!.id,
    config.toJson(),
  ]);
}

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
  });
  final Map<String, String> labels = config.labels!;
  final Map<String, int> limits = config.limits!;
  final List<Map<String, Map<String, DateTime>>> dates = config.dates!;
  port.send([
    labels['region'],
    limits['max'],
    dates.single['batch']!['start']!.year,
    config.toJson(),
  ]);
}

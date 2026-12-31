import 'dart:isolate';

import 'package:dio/dio.dart';

import 'generated/generated.dart';

void main(List<String> args, SendPort port) {
  final config = Config.fromJson({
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
  });
  // The static types are part of the test: a wrong one does not compile.
  final Map<String, String> _ = config.labels!;
  final Map<String, String> _ = config.closed!;
  final Map<String, String?> _ = config.optional!;
  final Map<String, num> _ = config.numbers!;
  final Map<String, Item> _ = config.items!;
  final Map<String, ConfigMixedValue> _ = config.mixed!;
  final Map<String, ConfigInlineValue> _ = config.inline!;
  final Map<String, Object?> _ = config.anything!;
  final Future<Map<String, int>> Function() _ =
      ApiClient(dio: Dio()).labels.getLabels;

  final extended = Extended.fromJson({'id': 1, 'x-a': 'one'});
  final Map<String, String> _ = extended.additionalProperties;
  final composed = Composed.fromJson({'id': 1, 'x-a': true});
  final Map<String, bool> _ = composed.additionalProperties;
  port.send([config.toJson(), extended.toJson(), composed.toJson()]);
}

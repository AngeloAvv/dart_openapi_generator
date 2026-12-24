// Driver of test/e2e/type_arrays_e2e_test.dart.
import 'dart:convert';
import 'dart:isolate';

import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  Object? roundTrip(Map<String, dynamic> json) =>
      jsonDecode(jsonEncode(Thing.fromJson(json).toJson()));
  port.send({
    'items': jsonDecode(
      jsonEncode([
        for (final item in [1, 'a'])
          GetThingResponseItem.fromJson(item).toJson(),
      ]),
    ),
    'first': roundTrip({
      'any': ['a'],
      'list': 'a',
      'pair': [1, 2],
      'nothing': null,
      'code': 2,
      'values': ['a', 1],
      'either': {'v': 7},
    }),
    'second': roundTrip({
      'any': 'a',
      'list': [1, 'a'],
      'nothing': null,
      'either': true,
    }),
  });
}

import 'dart:convert';
import 'dart:isolate';

import 'generated/generated.dart';

void main(List<String> args, SendPort port) {
  final wire = {
    'direct': [
      {
        'a': [
          {'b': <Object>[]},
        ],
      },
    ],
    'inMap': {
      'k': [
        {
          'a': [
            [
              {'b': <Object>[]},
            ],
          ],
        },
      ],
    },
    'limits': {
      'a': [
        {'b': 1},
      ],
    },
    'nullableNodes': {
      'children': {
        'a': null,
        'b': {'children': <String, Object?>{}},
      },
    },
    'throughAlias': [
      {
        'a': [
          {'b': <Object>[]},
        ],
      },
    ],
    'throughArray': [
      {
        'a': [
          [
            {'b': <Object>[]},
          ],
        ],
      },
    ],
    'throughMap': [
      {
        'a': {
          'b': [
            {'c': <String, Object>{}},
          ],
        },
      },
    ],
  };
  final holder = Holder.fromJson(
    jsonDecode(jsonEncode(wire)) as Map<String, dynamic>,
  );
  final Map<String, List<Map<String, int>>>? limits = holder.limits;
  port.send({
    'wire': wire,
    'json': jsonEncode(holder.toJson()),
    'limit': limits!['a']![0]['b'],
  });
}

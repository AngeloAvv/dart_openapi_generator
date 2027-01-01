import 'dart:convert';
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
      ApiClient(transport: DioTransport(Dio())).labels.getLabels;

  final extended = Extended.fromJson({'id': 1, 'x-a': 'one'});
  final Map<String, String> _ = extended.additionalProperties;
  final composed = Composed.fromJson({'id': 1, 'x-a': true});
  final Map<String, bool> _ = composed.additionalProperties;
  final inline = InlineMembers.fromJson({'s-a': 'one', 'n-b': 1});
  final referenced = ReferencedMembers.fromJson({
    'id': 1,
    'x-a': 'one',
    'n-b': 1,
  });
  final wrapper = Wrapper.fromJson({
    'item': {'id': 1, 'x-a': 'one'},
    'precise': {'d-a': 1.5, 'n-b': 9007199254740993},
    'doubleOrEnum': {'d-a': 1.5, 'e-b': 9007199254740993},
    'enumOrDouble': {'d-a': 1.5, 'e-b': 9007199254740993},
    'doubleOrEnumLists': {
      'd-a': [1.5],
      'e-b': [9007199254740993],
    },
    'enumOrDoubleLists': {
      'd-a': [1.5],
      'e-b': [9007199254740993],
    },
    'doubleObjects': {
      'd-a': {
        'sizes': {'a': 1.5},
      },
      'n-b': {
        'sizes': {'b': 9007199254740993},
      },
    },
    'numberObjects': {
      'd-a': {
        'sizes': {'a': 1.5},
      },
      'n-b': {
        'sizes': {'b': 9007199254740993},
      },
    },
    'doubleLists': {
      'd-a': [1.5],
      'n-b': [9007199254740993],
    },
    'numberLists': {
      'd-a': [1.5],
      'n-b': [9007199254740993],
    },
    'amounts': {'i-a': 1, 'd-b': 2.5},
  });
  final Map<String, String> _ = wrapper.item!.additionalProperties;
  final Map<String, num> _ = wrapper.precise!;
  final Map<String, num> _ = wrapper.doubleOrEnum!;
  final Map<String, num> _ = wrapper.enumOrDouble!;
  final Map<String, List<num>> _ = wrapper.doubleOrEnumLists!;
  final Map<String, List<num>> _ = wrapper.enumOrDoubleLists!;
  final Map<String, WrapperDoubleObjectsValue> _ = wrapper.doubleObjects!;
  final Map<String, WrapperNumberObjectsValue> _ = wrapper.numberObjects!;
  final Map<String, List<num>> _ = wrapper.doubleLists!;
  final Map<String, List<num>> _ = wrapper.numberLists!;
  final Map<String, WrapperAmountsValue> _ = wrapper.amounts!;
  final pet = Pet.fromJson({'kind': 'Dog', 's-a': 'one', 'n-b': 1});
  port.send([
    config.toJson(),
    extended.toJson(),
    composed.toJson(),
    inline.toJson(),
    referenced.toJson(),
    wrapper.toJson(),
    // An int equals the double it is rounded to: only the text tells them apart.
    RegExp(r'9007199254740\d+(\.\d+)?')
        .allMatches(jsonEncode(wrapper.toJson()))
        .map((match) => match[0])
        .toSet()
        .toList(),
    pet is Dog,
    pet.toJson(),
  ]);
}

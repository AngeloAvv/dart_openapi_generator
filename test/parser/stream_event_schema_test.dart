import 'dart:collection';

import 'package:dart_openapi_generator/src/model/openapi_parse_exception.dart';
import 'package:dart_openapi_generator/src/model/spec_document.dart';
import 'package:dart_openapi_generator/src/parser/openapi_parser.dart';
import 'package:dart_openapi_generator/src/parser/source_map.dart';
import 'package:test/test.dart';

/// Stop at two lookups per level so a regression fails before expanding
/// the entire tree. The extra lookup at the root allows for a back edge.
class _Definitions extends MapView<String, dynamic> {
  _Definitions(super.map);

  int _reads = 0;

  @override
  dynamic operator [](Object? key) {
    if (++_reads > 2 * length) fail('Too many lookups for $length schemas');
    return super[key];
  }
}

Map<String, dynamic> _ref(String name) => {r'$ref': '#/x-events/$name'};

ResponseObject _parse(Map<String, dynamic> definitions, String root) {
  final spec = const OpenApiParser().parse({
    'openapi': '3.2.0',
    'info': {'title': 'Events', 'version': '1'},
    'x-events': definitions,
    'paths': {
      '/events': {
        'get': {
          'responses': {
            '200': {
              'description': 'Events',
              'content': {
                'text/event-stream': {'itemSchema': _ref(root)},
              },
            },
          },
        },
      },
    },
  }, const SourceMap({}));
  return spec.operations.single.responses['200']!;
}

void main() {
  for (final keyword in ['allOf', 'oneOf', 'anyOf']) {
    for (final cyclic in [false, true]) {
      final graph = cyclic ? 'cyclic' : 'acyclic';
      test('shared $graph $keyword through a wrapper stays bounded', () {
        const depth = 40;
        final definitions = _Definitions({
          'L0': {
            if (cyclic) 'allOf': [_ref('L$depth')],
            'properties': {
              'data': {'type': 'string'},
            },
          },
          for (var i = 1; i <= depth; i++)
            'L$i': {
              keyword: [
                _ref('L${i - 1}'),
                // Reach the same target through a different parent and spelling.
                {
                  'allOf': [_ref('%4C${i - 1}')],
                },
              ],
            },
        });
        final response = _parse(definitions, 'L$depth');
        expect(response.stream!.isText, isTrue);
      });
    }
  }

  test('repeated siblings stay bounded even with a back edge', () {
    const depth = 40;
    final definitions = _Definitions({
      'L0': {
        'properties': {
          'data': {'type': 'string'},
        },
        'allOf': [_ref('L$depth')],
      },
      for (var i = 1; i <= depth; i++)
        'L$i': {
          'allOf': [_ref('L${i - 1}'), _ref('%4C${i - 1}')],
        },
    });
    final response = _parse(definitions, 'L$depth');
    expect(response.stream!.isText, isTrue);
  });

  test('a shared variant keeps the discriminator of each union', () {
    Map<String, dynamic> union(String name) => {
      'oneOf': [_ref('Text')],
      'discriminator': {
        'propertyName': 'event',
        'mapping': {name: '#/x-events/Text'},
      },
    };
    final response = _parse({
      'Root': {
        'anyOf': [union('first'), union('second'), _ref('Count')],
      },
      'Text': {
        'properties': {
          'data': {'type': 'string'},
        },
      },
      'Count': {
        'properties': {
          'event': {'const': 'count'},
          'data': {'type': 'integer'},
        },
      },
    }, 'Root');
    expect(response.stream!.events!.byName, {
      'first': 0,
      'second': 0,
      'count': 1,
    });
  });

  test('a cycle cut in one branch does not hide data in another', () {
    final response = _parse({
      'Root': {
        'oneOf': [_ref('A'), _ref('B'), _ref('Count')],
        'discriminator': {'propertyName': 'event'},
      },
      'A': {
        'properties': {
          'data': {'type': 'string'},
        },
        'allOf': [_ref('B')],
      },
      'B': {
        'allOf': [_ref('A')],
      },
      'Count': {
        'properties': {
          'event': {'const': 'count'},
          'data': {'type': 'integer'},
        },
      },
    }, 'Root');
    expect(response.stream!.events!.byName, {'A': 0, 'B': 0, 'count': 1});
  });

  test('entering a cycle at another schema changes the inherited data', () {
    Map<String, dynamic> event(String type, String parent) => {
      'properties': {
        'data': {'type': type},
      },
      'allOf': [_ref(parent)],
    };
    final response = _parse({
      'Root': {
        'anyOf': [_ref('A'), _ref('B')],
        'discriminator': {'propertyName': 'event'},
      },
      'A': event('string', 'B'),
      'B': event('integer', 'A'),
    }, 'Root');
    final events = response.stream!.events!;
    expect(events.byName, {'A': 0, 'B': 1});
    expect(events.texts, {1});
  });

  test('a circular chain of data wrappers reports the offending branch', () {
    expect(
      () => _parse({
        'Event': {
          'properties': {'data': _ref('Payload')},
        },
        'Payload': {
          'anyOf': [
            _ref('Wrapper'),
            {'type': 'null'},
          ],
        },
        'Wrapper': {
          'oneOf': [_ref('%50ayload')],
        },
      }, 'Event'),
      throwsA(
        isA<OpenApiParseException>().having(
          (e) => e.jsonPointer,
          'jsonPointer',
          '#/x-events/Wrapper/oneOf/0',
        ),
      ),
    );
  });
}

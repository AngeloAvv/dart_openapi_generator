import 'dart:convert';
import 'dart:io';

import 'package:dart_openapi_generator/src/builder/open_api_builder.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

Future<GeneratedFiles> _generate(
  Map<String, Object?> schemas, {
  String version = '3.1.0',
  Map<String, Object?> paths = const {},
}) async {
  final dir = Directory.systemTemp.createTempSync('composition');
  addTearDown(() => dir.deleteSync(recursive: true));
  final spec = File(p.join(dir.path, 'spec.json'))..writeAsStringSync(
    jsonEncode({
      'openapi': version,
      'info': {'title': 't', 'version': '1'},
      'paths': paths,
      'components': {'schemas': schemas},
    }),
  );
  return generateFixture(spec.path);
}

/// The value of [expression] against the code generated from [schemas].
Future<Object?> _evaluate(
  Map<String, Object?> schemas,
  String expression, {
  Map<String, Object?> paths = const {},
}) async =>
    runGeneratedSource((await _generate(schemas, paths: paths)).files, '''
import 'dart:isolate';

import 'generated/generated.dart';

void main(List<String> args, SendPort port) => port.send($expression);
''');

Map<String, Object?> _ref(String name, [Map<String, Object?>? siblings]) => {
  r'$ref': '#/components/schemas/$name',
  ...?siblings,
};

Map<String, Object?> _object(Map<String, Object?> properties) => {
  'type': 'object',
  'properties': properties,
};

const _string = {'type': 'string'};
const _integer = {'type': 'integer'};

final _animal = {
  'Animal': {
    ..._object({'kind': _string}),
    'required': ['kind'],
    'discriminator': {
      'propertyName': 'kind',
      'mapping': {'cat': '#/components/schemas/Cat'},
    },
  },
  'Cat': {
    'allOf': [_ref('Animal')],
    'properties': {'meows': _string},
  },
};

void main() {
  test('a default with no tag takes the defaultMapping', () async {
    final result = await _evaluate({
      'U': {
        'oneOf': [
          {
            ..._object({'kind': _string, 'a': _string}),
            'required': ['a'],
          },
          _ref('D'),
        ],
        'discriminator': {
          'propertyName': 'kind',
          'defaultMapping': '#/components/schemas/D',
        },
      },
      'D': _object({'kind': _string}),
      'Holder': _object({
        'u': _ref('U', {'default': <String, Object?>{}}),
      }),
    }, "'\${Holder.fromJson({}).u.runtimeType}'");
    expect(result, 'D');
  });

  test('an anonymous union inside allOf is a warning', () async {
    final generated = await _generate({
      'Wrap': {
        'allOf': [
          {
            'properties': {'id': _string},
            'oneOf': [
              _object({'a': _string}),
              _object({'b': _string}),
            ],
          },
        ],
      },
    });
    expect(generated.warnings.single, contains('"Wrap" is a oneOf'));
  });

  test('a default declared beside a union keeps its turn', () async {
    final result = await _evaluate({
      'A': _object({'a': _string}),
      'U': {
        'properties': {
          'x': {..._integer, 'default': 1},
        },
        'oneOf': [_ref('A')],
      },
      'Other': _object({
        'x': {..._integer, 'default': 2},
      }),
      'C': {
        'allOf': [_ref('U'), _ref('Other')],
      },
    }, 'C.fromJson({}).x');
    expect(result, 1);
  });

  test('a subtype with keywords beside its \$ref is no alias', () async {
    final generated = await _generate({
      ..._animal,
      'Extra': _ref('Cat', {'additionalProperties': _integer}),
    });
    expect(
      generated.files['models/animal.dart'],
      contains("'Extra' => Extra.fromJson(json)"),
    );
  });

  test('3.0 ignores what is beside a \$ref: it is an alias', () async {
    final generated = await _generate(version: '3.0.3', {
      ..._animal,
      'Extra': _ref('Cat', {
        'properties': {'extra': _string},
      }),
    });
    expect(generated.files['models/animal.dart'], isNot(contains('Extra')));
  });

  test('a defaultMapping to such a subtype stays on it', () async {
    final animal = _animal['Animal']!;
    final generated = await _generate({
      ..._animal,
      'Animal': {
        ...animal,
        'discriminator': {
          'propertyName': 'kind',
          'defaultMapping': '#/components/schemas/Extra',
        },
      },
      'Extra': _ref('Cat', {
        'properties': {'extra': _string},
        'required': ['extra'],
      }),
    });
    expect(
      generated.files['models/animal.dart'],
      contains('_ => Extra.fromJson(json)'),
    );
  });

  test('a \$ref to a boolean schema is inspected like the schema', () async {
    Map<String, Object?> response(String mediaType, Map<String, Object?> of) =>
        {
          'get': {
            'operationId': mediaType.replaceAll(RegExp('[^a-z]'), 'x'),
            'responses': {
              '200': {
                'description': 'ok',
                'content': {mediaType: of},
              },
            },
          },
        };
    final any = {'schema': _ref('Anything')};
    await _generate(
      {'Anything': true},
      paths: {
        '/range': response('application/*', any),
        '/lines': response('application/jsonl', any),
        '/events': response('text/event-stream', {
          'itemSchema': _ref('Anything'),
        }),
      },
    );
  });

  test('event data `true` is as `{}`', () async {
    Future<Map<String, String>> generate(Object data) async =>
        (await _generate(
          const {},
          paths: {
            '/events': {
              'get': {
                'operationId': 'events',
                'responses': {
                  '200': {
                    'description': 'ok',
                    'content': {
                      'text/event-stream': {
                        'itemSchema': _object({'data': data}),
                      },
                    },
                  },
                },
              },
            },
          },
        )).files;
    expect(await generate(true), await generate(const <String, Object?>{}));
  });

  test('a \$ref to `false` is left out like `false`', () async {
    Future<Map<String, String>> generate(Object never) async =>
        (await _generate(
          {'Never': false},
          paths: {
            '/events': {
              'get': {
                'operationId': 'events',
                'responses': {
                  '200': {
                    'description': 'ok',
                    'content': {
                      'text/event-stream': {
                        'itemSchema': _object({'data': never, 'event': never}),
                      },
                    },
                  },
                },
              },
            },
            '/file': {
              'get': {
                'operationId': 'file',
                'responses': {
                  '200': {
                    'description': 'ok',
                    'content': {
                      'application/*': {
                        'schema': {
                          'oneOf': [
                            never,
                            {..._string, 'format': 'binary'},
                          ],
                        },
                      },
                    },
                  },
                },
              },
            },
          },
        )).files;
    expect(await generate(_ref('Never')), await generate(false));
  });

  test('a component extending a \$ref names its inline models', () async {
    final generated = await _generate({
      'Base': _object({'b': _string}),
      'Pet': _ref('Base', {
        'properties': {
          'detail': _object({'n': _string}),
        },
      }),
    });
    expect(generated.files.keys, contains('models/pet_detail.dart'));
  });

  test('a composed variant takes the keys of every pattern', () async {
    final result = await _evaluate({
      'Cat': {
        'type': 'object',
        'patternProperties': {'^i': _integer},
      },
      'Pet': {
        'patternProperties': {'^s': _string},
        'properties': {'id': _string},
        'allOf': [_ref('Cat')],
        'oneOf': [_ref('Cat')],
      },
    }, "Pet.fromJson({'s1': 'hello', 'i1': 1}).toJson()");
    expect(result, {'s1': 'hello', 'i1': 1});
  });

  test('a subtype takes the patterns declared beside its union', () async {
    final result = await _evaluate({
      'A': _object({'a': _string}),
      'U': {
        'patternProperties': {'^s': _string},
        'oneOf': [_ref('A')],
      },
      'X': {
        'allOf': [_ref('U')],
        'patternProperties': {'^i': _integer},
      },
    }, "X.fromJson({'s1': 'hello', 'i1': 1}).toJson()");
    expect(result, {'s1': 'hello', 'i1': 1});
  });

  test('a subtype keeps the properties beside its allOf of a union', () async {
    final result = await _evaluate({
      'A': _object({'a': _string}),
      'U': {
        'properties': {'id': _string},
        'oneOf': [_ref('A')],
      },
      'X': {
        'allOf': [_ref('U')],
        'properties': {'b': _string},
      },
    }, "X.fromJson({'id': 'i', 'b': 'x'}).toJson()");
    expect(result, {'id': 'i', 'b': 'x'});
  });

  group('a variant is not reused when the shared part changes it:', () {
    for (final (what, shared, input, output) in [
      (
        'readOnly',
        {
          'properties': {
            'id': {..._string, 'readOnly': true},
          },
        },
        "{'id': 'x'}",
        <String, Object?>{},
      ),
      (
        'writeOnly',
        {
          'properties': {
            'id': {..._string, 'writeOnly': true},
          },
        },
        "{}",
        <String, Object?>{},
      ),
      (
        'a default',
        {
          'properties': {
            'id': {..._string, 'default': 'd'},
          },
        },
        "{}",
        {'id': 'd'},
      ),
      (
        'open additional properties',
        {
          'allOf': [
            {'type': 'object', 'additionalProperties': true},
          ],
        },
        "{'extra': 1}",
        {'extra': 1},
      ),
    ]) {
      test(what, () async {
        final schemas = {
          'Cat': _object({'id': _string}),
          'Pet': {
            ...shared,
            'oneOf': [_ref('Cat')],
          },
        };
        expect(
          await _evaluate(schemas, 'Pet.fromJson($input).toJson()'),
          output,
        );
        final generated = await _generate(schemas);
        expect(generated.files['models/pet.dart'], contains('class PetCat'));
      });
    }
  });

  test('oneOf is reported when anyOf only constrains', () async {
    final generated = await _generate({
      'Cat': _object({'id': _string}),
      'Pet': {
        'properties': {'id': _string},
        'anyOf': [
          {
            'required': ['id'],
          },
        ],
        'oneOf': [_ref('Cat')],
      },
    });
    expect(generated.warnings.single, contains('"oneOf" is not part'));
  });

  test('a false branch admits no null', () {
    expect(
      _generate({
        'N': {
          'type': 'null',
          'anyOf': [false, _string],
        },
      }),
      throwsA(
        predicate((e) => '$e'.contains('no value is valid'), 'no valid value'),
      ),
    );
  });

  test('a subtype adding nothing to its union decodes as itself', () async {
    final result = await _evaluate(
      {
        'Square': {
          'allOf': [_ref('Shape')],
        },
        'Shape': {
          'properties': {'id': _string},
          'oneOf': [_ref('Square')],
        },
        'Holder': _object({
          's': _ref('Square'),
          'all': {'type': 'array', 'items': _ref('Square')},
        }),
      },
      "Holder.fromJson({'s': {'id': 'a'}, 'all': [<String, dynamic>{}]}).toJson()",
    );
    expect(result, {
      's': {'id': 'a'},
      'all': [<String, Object?>{}],
    });
  });

  test('a file declared beside a union makes a multipart model', () async {
    Map<String, Object?> body(String mediaType) => {
      'requestBody': {
        'content': {
          mediaType: {'schema': _ref('Upload')},
        },
      },
      'responses': {
        '204': {'description': 'ok'},
      },
    };
    final generated = await _generate(
      {
        'A': _object({'a': _string}),
        'U': {
          'properties': {
            'file': {..._string, 'format': 'binary'},
          },
          'oneOf': [_ref('A')],
        },
        'Upload': {
          'allOf': [_ref('U')],
          'properties': {'name': _string},
        },
      },
      paths: {
        '/files': {
          'post': {'operationId': 'send', ...body('multipart/form-data')},
          'put': {'operationId': 'store', ...body('application/json')},
        },
      },
    );
    expect(
      generated.warnings,
      contains(contains('Model "Upload" is sent as a multipart/form-data')),
    );
  });

  test('a deprecation reason of an allOf beside a \$ref applies', () async {
    final generated = await _generate({
      'Id': _string,
      'Holder': _object({
        'old': _ref('Id', {
          'allOf': [
            {'deprecated': true, 'description': 'gone soon'},
          ],
        }),
      }),
    });
    expect(
      generated.files['models/holder.dart'],
      contains("@Deprecated('gone soon')"),
    );
  });

  test('flags and defaults of an allOf beside a \$ref apply', () async {
    final result = await _evaluate({
      'Id': _string,
      'Holder': _object({
        'seen': _ref('Id', {
          'allOf': [
            {'readOnly': true},
          ],
        }),
        'size': _ref('Id', {
          'allOf': [
            {'default': 'm'},
          ],
        }),
      }),
    }, "Holder.fromJson({'seen': 'x'}).toJson()");
    expect(result, {'size': 'm'});
  });

  group('what is beside a union with a scalar branch reaches a subtype:', () {
    Map<String, Object?> schemas(String nested) => {
      'U': {
        'properties': {
          'm': {'type': 'object', 'additionalProperties': _ref(nested)},
        },
        'oneOf': [_string],
      },
      'X': {
        'allOf': [_ref('U')],
      },
    };

    test('map values', () async {
      final generated = await _generate({
        ...schemas('N'),
        'N': _object({
          'n': {
            'type': 'number',
            'enum': [1.5, 2],
          },
        }),
      });
      expect(
        generated.files['models/n.dart'],
        contains("fromJson(json['n'] as num)"),
      );
    });

    test('uses of a multipart model', () async {
      Map<String, Object?> content(String type, String schema) => {
        type: {'schema': _ref(schema)},
      };
      final generated = await _generate(
        {
          ...schemas('F'),
          'F': _object({
            'file': {..._string, 'format': 'binary'},
          }),
        },
        paths: {
          '/files': {
            'post': {
              'operationId': 'send',
              'requestBody': {'content': content('multipart/form-data', 'F')},
              'responses': {
                '200': {
                  'description': 'ok',
                  'content': content('application/json', 'X'),
                },
              },
            },
          },
        },
      );
      expect(
        generated.warnings,
        contains(contains('Model "F" is sent as a multipart/form-data')),
      );
    });
  });

  test(
    'a shared getter of a file has the type of the multipart model',
    () async {
      final result = await _evaluate(
        {
          'Cat': _object({
            'file': {..._string, 'format': 'binary'},
          }),
          'U': {
            'properties': {
              'file': {..._string, 'format': 'binary'},
            },
            'oneOf': [_ref('Cat')],
          },
        },
        "'\${Cat().file.runtimeType}'",
        paths: {
          '/files': {
            'post': {
              'operationId': 'send',
              'requestBody': {
                'content': {
                  'multipart/form-data': {'schema': _ref('Cat')},
                },
              },
              'responses': {
                '204': {'description': 'ok'},
              },
            },
          },
        },
      );
      expect(result, 'Null');
    },
  );

  test('flags and defaults beside a \$ref to `true` apply', () async {
    Map<String, Object?> beside(Map<String, Object?> member) =>
        _ref('Anything', {
          'allOf': [member],
        });
    final schemas = {
      'Anything': true,
      'Holder': _object({
        'seen': beside({'readOnly': true}),
        'size': beside({'default': 'm'}),
        'old': beside({'deprecated': true, 'description': 'gone soon'}),
      }),
    };
    expect(
      await _evaluate(schemas, "Holder.fromJson({'seen': 'x'}).toJson()"),
      {'size': 'm'},
    );
    expect(
      (await _generate(schemas)).files['models/holder.dart'],
      contains("@Deprecated('gone soon')"),
    );
  });

  test('a variant takes nullable pattern values', () async {
    final result = await _evaluate({
      'Cat': {
        'type': 'object',
        'properties': {'id': _string},
        'patternProperties': {'^s': _string},
      },
      'Pet': {
        'patternProperties': {
          '^s': {
            'type': ['string', 'null'],
          },
        },
        'oneOf': [_ref('Cat')],
      },
    }, "Pet.fromJson({'s1': null}).toJson()");
    expect(result, {'s1': null});
  });

  test('`additionalProperties: true` beside a union opens variants', () async {
    final result = await _evaluate({
      'Cat': _object({'id': _string}),
      'Pet': {
        'additionalProperties': true,
        'oneOf': [_ref('Cat')],
      },
    }, "Pet.fromJson({'extra': 1}).toJson()");
    expect(result, {'extra': 1});
  });

  test('a `true` union branch classifies as `{}`', () async {
    Future<Map<String, String>> generate(Object any) async {
      Map<String, Object?> get(String id, String type, String key, Object of) =>
          {
            'get': {
              'operationId': id,
              'responses': {
                '200': {
                  'description': 'ok',
                  'content': {
                    type: {key: of},
                  },
                },
              },
            },
          };
      final union = {
        'anyOf': [
          any,
          {..._string, 'format': 'binary'},
        ],
      };
      return (await _generate(
        const {},
        paths: {
          '/file': get('file', 'application/*', 'schema', union),
          '/events': get(
            'events',
            'text/event-stream',
            'itemSchema',
            _object({'data': union}),
          ),
        },
      )).files;
    }

    expect(await generate(true), await generate(const <String, Object?>{}));
  });

  group('inline \$ref siblings in 3.1:', () {
    final base = {
      ..._object({'id': _string, 'x': _string}),
      'required': ['id'],
    };
    final required = _ref('Base', {
      'required': ['x'],
    });
    final properties = _ref('Base', {
      'properties': {'extra': _string},
      'required': ['extra'],
    });

    Map<String, Object?> content(Object schema) => {
      'content': {
        'application/json': {'schema': schema},
      },
    };

    /// The files for [sibling] used in every inline position.
    Future<Map<String, String>> generate(Map<String, Object?> sibling) async =>
        (await _generate(
          {
            'Base': base,
            'Holder': _object({
              'one': sibling,
              'many': {'type': 'array', 'items': sibling},
              'map': {'type': 'object', 'additionalProperties': sibling},
              'either': {
                'oneOf': [sibling, _string],
              },
              'wrapped': {
                'allOf': [sibling],
              },
            }),
          },
          paths: {
            '/a': {
              'post': {
                'operationId': 'send',
                'parameters': [
                  {'name': 'filter', 'in': 'query', 'schema': sibling},
                ],
                'requestBody': content(sibling),
                'responses': {
                  '200': {'description': 'ok', ...content(sibling)},
                },
              },
            },
          },
        )).files;

    test('a required name makes a class in every position', () async {
      final files = await generate(required);
      final models = files.values.join();
      for (final name in [
        'HolderOne',
        'HolderManyItem',
        'HolderMapValue',
        'HolderEitherVariant0',
        'SendRequest',
        'SendResponse',
        'SendFilter',
      ]) {
        expect(models, matches('class $name\\w* '), reason: name);
      }
      // What `Base` declares does not change.
      expect(models, contains('Base.id'));
      expect(models, isNot(contains("ArgumentError.notNull('Base.x')")));
    });

    test('properties reach a parameter', () async {
      final files = await generate(properties);
      expect(files.values.join(), matches(RegExp(r'class SendFilter\w* ')));
    });

    test('siblings beside a non-object keep its type', () async {
      final generated = await _generate(
        {'Code': _string},
        paths: {
          '/a': {
            'get': {
              'operationId': 'get',
              'parameters': [
                {
                  'name': 'g',
                  'in': 'header',
                  'schema': _ref('Code', {
                    'properties': {'a': _string},
                  }),
                },
              ],
              'responses': {
                '204': {'description': 'ok'},
              },
            },
          },
        },
      );
      expect(
        generated.files['services/default_api.dart'],
        contains('String? g'),
      );
    });

    test('a nullable target stays nullable', () async {
      final result = await _evaluate({
        'Base': {
          'type': ['object', 'null'],
          'properties': {'x': _string},
        },
        'Holder': {
          ..._object({'base': required}),
          'required': ['base'],
        },
      }, "Holder.fromJson({'base': null}).toJson()");
      expect(result, {'base': null});
    });

    test('siblings that change nothing keep the type', () async {
      final files = await generate(
        _ref('Base', {
          'required': ['id'],
        }),
      );
      expect(
        files.values.join(),
        isNot(matches(r'class (HolderOne|HolderManyItem|Send\w+) ')),
      );
    });
  });

  group('`null` beside a \$ref:', () {
    final nullable = {
      'type': ['object', 'null'],
      'properties': {'x': _string},
    };
    final extra = {
      'properties': {'extra': _string},
    };
    for (final (what, siblings, admits) in [
      (
        'an untyped allOf member',
        {
          'allOf': [extra],
        },
        true,
      ),
      (
        'a member with a type listing null',
        {
          'allOf': [
            {
              ...extra,
              'type': ['object', 'null'],
            },
            _ref('Base'),
          ],
        },
        true,
      ),
      (
        'a member with a type excluding null',
        {
          'allOf': [
            {...extra, 'type': 'object'},
          ],
        },
        false,
      ),
      ('a sibling type excluding null', {...extra, 'type': 'object'}, false),
      (
        'a sibling type excluding null that adds nothing',
        {
          'type': 'object',
          'properties': {'x': _string},
        },
        false,
      ),
    ]) {
      test(what, () async {
        final schemas = {
          'Base': nullable,
          'Alias': _ref('Base', siblings),
          'Holder': {
            ..._object({
              'inline': _ref('Base', siblings),
              'named': _ref('Alias'),
            }),
            'required': ['inline', 'named'],
          },
        };
        final holder = (await _generate(schemas)).files['models/holder.dart']!;
        for (final field in ['inline', 'named']) {
          expect(
            holder,
            matches(RegExp('final \\w+${admits ? r'\?' : ''} $field;')),
          );
        }
      });
    }

    test('union branches beside the \$ref', () async {
      final result = await _evaluate({
        'Base': nullable,
        'Holder': {
          ..._object({
            'base': _ref('Base', {
              'anyOf': [
                extra,
                {
                  'properties': {'other': _string},
                },
              ],
            }),
          }),
          'required': ['base'],
        },
      }, "Holder.fromJson({'base': null}).toJson()");
      expect(result, {'base': null});
    });

    for (final (order, reversed) in [('first', false), ('second', true)]) {
      test('a target two branches reference, nullable one $order', () async {
        final branches = [
          _ref('N', {
            ..._object({'a': _string}),
          }),
          _ref('N', {
            'properties': {'b': _string},
          }),
        ];
        final result = await _evaluate({
          'N': nullable,
          'Base': {
            'properties': {'common': _string},
            'anyOf': reversed ? branches.reversed.toList() : branches,
          },
          'Holder': {
            ..._object({'base': _ref('Base', extra)}),
            'required': ['base'],
          },
        }, "Holder.fromJson({'base': null}).toJson()");
        expect(result, {'base': null});
      });
    }

    test('a branch referencing its own union terminates', () async {
      final generated = await _generate({
        'Base': {
          'anyOf': [
            _ref('Base', extra),
            {
              ..._object({'a': _string}),
              'type': ['object', 'null'],
            },
          ],
        },
        'Holder': _object({'base': _ref('Base', extra)}),
      });
      expect(generated.files, contains('models/holder.dart'));
    });

    test('the value round-trips', () async {
      final result = await _evaluate({
        'Base': nullable,
        'Holder': {
          ..._object({
            'base': _ref('Base', {
              'allOf': [extra],
            }),
          }),
          'required': ['base'],
        },
      }, "Holder.fromJson({'base': null}).toJson()");
      expect(result, {'base': null});
    });
  });

  test('`additionalProperties: true` beside a \$ref keeps the keys', () async {
    final open = _ref('Base', {'additionalProperties': true});
    final result = await _evaluate(
      {
        'Base': _object({'id': _string}),
        'Open': open,
        'Holder': _object({'inline': open, 'named': _ref('Open')}),
      },
      "Holder.fromJson({'inline': {'id': 'a', 'extra': 1}, "
      "'named': {'extra': 2}}).toJson()",
    );
    expect(result, {
      'inline': {'extra': 1, 'id': 'a'},
      'named': {'extra': 2},
    });
  });
}

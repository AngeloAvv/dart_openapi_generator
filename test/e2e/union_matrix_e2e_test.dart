import 'dart:convert';
import 'dart:io';

import 'package:dart_openapi_generator/src/date_time_converter.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

typedef Json = Map<String, dynamic>;

/// Every kind of value, in every shape of union, everywhere a union is sent
/// or decoded. A value given to a union is written as it is where its own type
/// is declared, so each case is compared with that one, or with the JSON of the
/// value where that is what is sent.
void main() {
  late Map<String, String> sent;

  setUpAll(() async => sent = await _run(_matrix()));

  for (final site in _sites.keys) {
    test('a union is written as the type of its value: $site', () {
      final wrong = <String>[];
      var compared = 0;
      for (final MapEntry(key: value, value: (_, _, json)) in _values.entries) {
        for (final MapEntry(key: shape, value: (schema: _, :like))
            in _shapes.entries) {
          final got = sent[_id(site, shape, value)];
          if (got == null || shape == like) continue;
          final wire = jsonEncode(like == 'list' ? [json] : json);
          final expected = switch (site) {
            'response' => wire,
            'model' => '{"optional":$wire,"required":$wire}',
            'json' => ' application/json $wire',
            'mergepatch' => ' application/merge-patch+json $wire',
            _ => sent[_id(site, like, value)],
          };
          compared++;
          if (got != expected) {
            wrong.add('$shape of $value: "$got", not "$expected"');
          }
        }
      }
      expect(wrong, isEmpty);
      expect(compared, greaterThan(50));
      expect(sent.values.where((v) => v.startsWith('THROWS')), isEmpty);
    });
  }

  group('a value', () {
    const day = '2026-01-02T00%3A00%3A00.000Z';
    late Map<String, String> sent;

    setUpAll(() async {
      sent = await _run([
        for (final MapEntry(:key, value: (parameter, value, _))
            in cases.entries)
          _Case(key, parameter: parameter, value: value),
      ]);
    });

    for (final MapEntry(:key, value: (_, _, expected)) in cases.entries) {
      test('is written by its runtime type: $key', () {
        expect(sent[key], expected.replaceAll('DAY', day));
      });
    }
  });

  test('a body follows the date_time_converter', () async {
    final items = _array(_oneOf([_dateTime, _boolean, _map(_dateTime)]));
    final sent = await _run([
      _Case(
        'stamps',
        body: ('application/json', items),
        value:
            '[StampsRequestItemDateTime($_at), '
            "StampsRequestItemVariant2(additionalProperties: {'a': $_at})]",
      ),
    ], dateTimeConverter: DateTimeConverter.timestamp);
    expect(
      sent['stamps'],
      ' application/json [1767312000000,{"a":1767312000000}]',
    );
  });
}

/// Values whose own type is not written this way: parameter, value, target.
final cases = <String, (Json, String, String)>{
  'datemap': (
    _query(_oneOf([_boolean, _map(_dateTime)])),
    "{'a': $_at}",
    '?a=DAY',
  ),
  'enummap': (
    _query(_oneOf([_boolean, _map(_ref('Color'))]), {
      'style': 'deepObject',
      'explode': true,
    }),
    "{'a': Color.red}",
    '?p%5Ba%5D=red',
  ),
  'instant': (_query(_oneOf([_date, _dateTime])), _at, '?p=DAY'),
  'instants': (
    _query(_oneOf([_array(_date), _array(_dateTime)])),
    '[$_at]',
    '?p=DAY',
  ),
  'digits': (
    _query(_oneOf([_boolean, _array(_decimalNumber)]), {}, true),
    "[Decimal.parse('0.12345678901234567891')]",
    '?p=%5B0.12345678901234567891%5D',
  ),
  'nulls': (_query(_oneOf([_boolean, _array(_text)])), "['a', null]", '?p=a'),
  'idmaps': (
    _query(
      _oneOf([
        _boolean,
        _array(_map(_map({'type': 'string', 'format': 'uuid'}))),
      ]),
      {},
      true,
    ),
    "[{'a': {'b': UuidValue.fromString('$_uuid')}}]",
    '?p=%5B%7B%22a%22%3A%7B%22b%22%3A%22$_uuid%22%7D%7D%5D',
  ),
  // The names of the variables of the generated expressions.
  for (final name in ['e', 'v', 'k', 'e0', 'k0', 'value'])
    'named$name': (
      {
        ..._query(_oneOf([_array(_dateTime), _map(_dateTime), _dateTime])),
        'name': name,
      },
      '[$_at]',
      '?$name=DAY',
    ),
};

const Json _text = {'type': 'string'};
const Json _integer = {'type': 'integer'};
const Json _boolean = {'type': 'boolean'};
const Json _date = {'type': 'string', 'format': 'date'};
const Json _dateTime = {'type': 'string', 'format': 'date-time'};
const Json _decimalNumber = {'type': 'number', 'format': 'decimal'};
const _at = 'DateTime.utc(2026, 1, 2)';
const _instant = '2026-01-02T00:00:00.000Z';
const _uuid = '123e4567-e89b-12d3-a456-426614174000';

Json _ref(String name) => {r'$ref': '#/components/schemas/$name'};
Json _array(Json items) => {'type': 'array', 'items': items};
Json _map(Json value) => {'type': 'object', 'additionalProperties': value};
Json _oneOf(List<Json> branches) => {'oneOf': branches};
Json _content(String type, Json schema) => {
  'content': {
    type: {'schema': schema},
  },
};

Json _parameter(String location, Json schema, [Json keywords = const {}]) => {
  'name': 'p',
  'in': location,
  if (location == 'path') 'required': true,
  'schema': schema,
  ...keywords,
};

Json _query(Json schema, [Json keywords = const {}, bool json = false]) =>
    json
        ? {'name': 'p', 'in': 'query', ..._content('application/json', schema)}
        : _parameter('query', schema, keywords);

/// Each value: its schema, the Dart expression giving it and its JSON form.
final _values = <String, (Json, String, Object?)>{
  'text': (_text, "'a/b c,d&e'", 'a/b c,d&e'),
  'integer': (_integer, '7', 7),
  'number': ({'type': 'number'}, '1.5', 1.5),
  'boolean': (_boolean, 'true', true),
  'date': (_date, _at, '2026-01-02'),
  'datetime': (_dateTime, _at, _instant),
  'decimal': (
    {'type': 'string', 'format': 'decimal'},
    "Decimal.parse('1.5')",
    '1.5',
  ),
  'decimalnumber': (_decimalNumber, "Decimal.parse('1.5')", 1.5),
  'uuid': (
    {'type': 'string', 'format': 'uuid'},
    "UuidValue.fromString('$_uuid')",
    _uuid,
  ),
  'constant': ({'const': 'k'}, "'k'", 'k'),
  'choice': (
    {
      'type': 'string',
      'enum': ['x y', 'z'],
    },
    "'x y'",
    'x y',
  ),
  'color': (_ref('Color'), 'Color.red', 'red'),
  'free': ({'type': 'object'}, "{'a': 'x y', 'b': 2}", {'a': 'x y', 'b': 2}),
  'pet': (
    _ref('Pet'),
    "Pet(at: $_at, name: 'n m')",
    {'at': _instant, 'name': 'n m'},
  ),
  'texts': (_array(_text), "['a,b', 'c d']", ['a,b', 'c d']),
  'dates': (_array(_date), '[$_at]', ['2026-01-02']),
  'datetimes': (_array(_dateTime), '[$_at]', [_instant]),
  'colors': (_array(_ref('Color')), '[Color.red]', ['red']),
  'none': (_array(_text), '<String>[]', <Object?>[]),
};

/// Each shape of union: its schema for a value, and the shape without a union
/// it is written like. The value of a `plain` one is itself, that of a `list`
/// one a list of it.
final _shapes = <String, ({Json? Function(String) schema, String like})>{
  'plain': (schema: (v) => _values[v]!.$1, like: 'plain'),
  'list': (schema: (v) => _array(_values[v]!.$1), like: 'list'),
  'inline': (schema: (v) => _oneOf([_values[v]!.$1, _other(v)]), like: 'plain'),
  'nested': (
    schema:
        (v) => _oneOf([
          _other(v),
          {
            'anyOf': [
              _values[v]!.$1,
              {'type': 'null'},
            ],
          },
        ]),
    like: 'plain',
  ),
  'alias': (schema: (v) => _oneOf([_ref('Alias$v'), _other(v)]), like: 'plain'),
  'wrapped': (
    schema:
        (v) => _oneOf([
          {
            'allOf': [_values[v]!.$1],
          },
          _other(v),
        ]),
    like: 'plain',
  ),
  'types': (schema: _types, like: 'plain'),
  'component': (schema: (v) => _ref('Union$v'), like: 'plain'),
  'outer': (
    schema: (v) => _oneOf([_ref('Union$v'), _ref('Other')]),
    like: 'plain',
  ),
  'items': (
    schema: (v) => _array(_oneOf([_values[v]!.$1, _other(v)])),
    like: 'list',
  ),
  'lists': (
    schema: (v) => _oneOf([_array(_other(v)), _array(_values[v]!.$1)]),
    like: 'list',
  ),
};

/// The shapes whose value is an instance of the class of a component.
const _componentShapes = {'component', 'outer'};

Json _other(String value) => value == 'boolean' ? _integer : _boolean;

/// The value as one of the types of a `type` array, when it has one.
Json? _types(String value) {
  final schema = _values[value]!.$1;
  if (schema['type'] is! String || schema.containsKey('enum')) return null;
  return {
    ...schema,
    'type': [schema['type'], _other(value)['type']],
  };
}

/// Each place a schema is used at, as a [_Case] for the schema.
final _sites = <String, _Case Function(String, Json)>{
  for (final (style, explode) in [
    ('simple', false),
    ('label', true),
    ('matrix', false),
    ('matrix', true),
  ])
    'path$style${explode ? 'exploded' : ''}': _at_('path', {
      'style': style,
      'explode': explode,
    }),
  'query': _at_('query'),
  'querycsv': _at_('query', {'explode': false}),
  'querypipes': _at_('query', {'style': 'pipeDelimited', 'explode': false}),
  'querydeep': _at_('query', {'style': 'deepObject', 'explode': true}),
  'reserved': _at_('query', {'allowReserved': true}),
  'reservedcsv': _at_('query', {'allowReserved': true, 'explode': false}),
  'queryjson': _in('query', 'application/json'),
  'pathjson': _in('path', 'application/json'),
  'querytext': _in('query', 'text/plain'),
  'headertext': _in('header', 'text/plain'),
  'querystringjson': _in('querystring', 'application/json'),
  'header': _at_('header'),
  'headerexploded': _at_('header', {'explode': true}),
  'headerjson': _in('header', 'application/json'),
  'json': (id, schema) => _Case(id, body: ('application/json', schema)),
  'mergepatch':
      (id, schema) => _Case(id, body: ('application/merge-patch+json', schema)),
  'urlencoded': _form('application/x-www-form-urlencoded'),
  'multipart': _form('multipart/form-data'),
  'response': (id, schema) => _Case(id, response: schema),
  'model': (id, schema) => _Case(id, model: schema),
};

_Case Function(String, Json) _at_(
  String location, [
  Json keywords = const {},
]) =>
    (id, schema) =>
        _Case(id, parameter: _parameter(location, schema, keywords));

_Case Function(String, Json) _in(String location, String type) =>
    (id, schema) => _Case(
      id,
      parameter: {
        'name': 'p',
        'in': location,
        if (location == 'path') 'required': true,
        ..._content(type, schema),
      },
    );

_Case Function(String, Json) _form(String type) =>
    (id, schema) => _Case(
      id,
      body: (
        type,
        {
          'type': 'object',
          'properties': {'f': schema},
        },
      ),
    );

String _id(String site, String shape, String value) => '$site$shape$value';

List<_Case> _matrix() {
  final result = <_Case>[];
  for (final MapEntry(key: site, value: build) in _sites.entries) {
    for (final MapEntry(key: name, value: (own, dart, json))
        in _values.entries) {
      for (final MapEntry(key: shape, value: (:schema, :like))
          in _shapes.entries) {
        final type = schema(name);
        // `text/plain` only holds a scalar, and no class of a component.
        // The class of a component that declares no property has no field.
        if (type == null ||
            shape == 'alias' && name == 'free' ||
            site.endsWith('text') &&
                (like == 'list' ||
                    json is Map ||
                    json is List ||
                    name == 'color' ||
                    _componentShapes.contains(shape))) {
          continue;
        }
        final isList = like == 'list';
        final wire = isList ? [json] : json;
        final id = _id(site, shape, name);
        final built = build(id, type);
        final isJson = site == 'json' || site == 'mergepatch';
        // A list of lists of objects or of dates is written with toString.
        if ((site == 'multipart' || site.startsWith('query')) &&
            isList &&
            json is List) {
          continue;
        }
        final encoded = "jsonDecode(r'${jsonEncode(wire)}')";
        // The class of an inline body is named after its operation.
        final hasClass =
            isJson &&
            (!isList || shape == 'lists') &&
            (shape != 'plain' || own.containsKey('enum') || name == 'free');
        result.add(
          built.withValue(switch (shape) {
            _ when site == 'urlencoded' || site == 'multipart' =>
              "${_class(id)}Request.fromJson({'f': $encoded})",
            _ when _componentShapes.contains(shape) =>
              'Union$name.fromJson($encoded)',
            // So is the class of an inline union in an array body.
            'items' when isJson =>
              '$encoded.map(${_class(id)}RequestItem.fromJson)'
                  '.toList().cast<${_class(id)}RequestItem>()',
            _ when hasClass => '${_class(id)}Request.fromJson($encoded)',
            _ => isList ? '[$dart]' : dart,
          }, wire),
        );
      }
    }
  }
  return result;
}

String _class(String id) => id[0].toUpperCase() + id.substring(1);

/// One operation or model: what it declares, and what is given to it.
final class _Case {
  final String id;
  final Json? parameter;
  final (String, Json)? body;
  final Json? response;
  final Json? model;
  final String value;
  final Object? wire;

  const _Case(
    this.id, {
    this.parameter,
    this.body,
    this.response,
    this.model,
    this.value = '',
    this.wire,
  });

  _Case withValue(String value, Object? wire) => _Case(
    id,
    parameter: parameter,
    body: body,
    response: response,
    model: model,
    value: value,
    wire: wire,
  );

  Json get operation => {
    'operationId': id,
    'tags': ['calls'],
    if (parameter != null) 'parameters': [parameter],
    if (body case (final type, final schema)?)
      'requestBody': {'required': true, ..._content(type, schema)},
    'responses': {
      if (response case final schema?)
        '200': {'description': 'x', ..._content('application/json', schema)}
      else
        '204': {'description': 'x'},
    },
  };

  bool get isInPath => parameter?['in'] == 'path';

  /// The statement recording this case under its [id].
  String get call {
    final json = "r'${jsonEncode(wire)}'";
    if (model != null) {
      final decoded =
          "${_class(id)}.fromJson({'optional': jsonDecode($json), "
          "'required': jsonDecode($json)})";
      return "  await decode('$id', $json, () async => $decoded.toJson());";
    }
    if (response != null) {
      return "  await decode('$id', $json, () => api.$id());";
    }
    final named =
        parameter == null || isInPath ? '' : '${parameter!['name']}: ';
    return "  await send('$id', () => api.$id($named$value));";
  }
}

/// Generates the client of [cases], runs every one and returns what each sent.
Future<Map<String, String>> _run(
  List<_Case> cases, {
  DateTimeConverter dateTimeConverter = DateTimeConverter.iso8601,
}) async {
  final spec = {
    'openapi': '3.2.0',
    'info': {'title': 'Unions', 'version': '1'},
    'paths': {
      for (final c in cases)
        if (c.model == null)
          c.isInPath ? '/${c.id}/{p}' : '/${c.id}': {
            c.body == null ? 'get' : 'post': c.operation,
          },
    },
    'components': {
      'schemas': {
        'Color': {
          'type': 'string',
          'enum': ['red', 'blue'],
        },
        'Pet': {
          'type': 'object',
          'required': ['name'],
          'properties': {'at': _dateTime, 'name': _text},
        },
        'Other': {
          'type': 'object',
          'required': ['other'],
          'properties': {'other': _text},
        },
        for (final MapEntry(:key, value: (schema, _, _))
            in _values.entries) ...{
          'Alias$key': schema,
          'Union$key': _types(key) ?? _oneOf([schema, _other(key)]),
        },
        for (final c in cases)
          if (c.model case final schema?)
            _class(c.id): {
              'type': 'object',
              'properties': {'optional': schema, 'required': schema},
              'required': ['required'],
            },
      },
    },
  };
  final dir = await Directory.systemTemp.createTemp('union_matrix');
  try {
    final file = File(p.join(dir.path, 'spec.json'))
      ..writeAsStringSync(jsonEncode(spec));
    final generated = await generateFixture(
      file.path,
      dateTimeConverter: dateTimeConverter,
    );
    final message = await runGeneratedSource(
      generated.files,
      _driver.replaceFirst('// CALLS', cases.map((c) => c.call).join('\n')),
    );
    return Map<String, String>.from(message as Map);
  } finally {
    await dir.delete(recursive: true);
  }
}

const _driver = r'''
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:decimal/decimal.dart';
import 'package:dio/dio.dart';
import 'package:uuid/uuid_value.dart';

import 'generated/generated.dart';

class _Adapter implements HttpClientAdapter {
  String reply = '';
  String sent = '';

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    var body = requestStream == null
        ? ''
        : utf8.decode([...await requestStream.expand((c) => c).toList()]);
    var type = '${options.headers['content-type'] ?? ''}';
    if (type.split('boundary=') case [_, final boundary]) {
      type = 'multipart';
      body = body.replaceAll(boundary, '');
    }
    sent = [
      options.uri.toString().replaceFirst('https://api.test', ''),
      if (options.headers['p'] case final header?) 'p: $header',
      if (requestStream != null) '$type $body',
    ].join(' ');
    return ResponseBody.fromString(
      reply,
      200,
      headers: {'content-type': ['application/json']},
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final adapter = _Adapter();
  final api = ApiClient(
    transport: DioTransport(Dio(BaseOptions(baseUrl: 'https://api.test'))
      ..httpClientAdapter = adapter),
  ).calls;
  final found = <String, String>{};
  Future<void> send(String id, Future<void> Function() call) async {
    try {
      await call();
      found[id] = adapter.sent.replaceFirst('/$id', '');
    } catch (error) {
      found[id] = 'THROWS $error';
    }
  }
  Future<void> decode(
    String id,
    String json,
    Future<Object?> Function() call,
  ) async {
    adapter.reply = json;
    try {
      // A scalar decoded as its own type is not JSON until it is encoded.
      found[id] = jsonEncode(await call(), toEncodable: _toJson);
    } catch (error) {
      found[id] = 'THROWS $error';
    }
    adapter.reply = '';
  }
// CALLS
  port.send(found);
}

Object? _toJson(Object? value) => switch (value) {
  DateTime() => value.toIso8601String(),
  UuidValue() || Decimal() => value.toString(),
  _ => (value as dynamic).toJson(),
};
''';

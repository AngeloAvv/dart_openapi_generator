// Driver of test/e2e/lenient_union_e2e_test.dart. Not analyzed in place: the
// test copies it next to the code generated from lenient_union.yaml (in
// lenient mode), then runs it in its own isolate. It decodes a response whose
// unions carry a discriminator value the client has never heard of, and sends
// what it found back to the test.
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'generated/generated.dart';

/// Answers every request with [body].
class _CannedAdapter implements HttpClientAdapter {
  final Object body;

  _CannedAdapter(this.body);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    jsonEncode(body),
    200,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );

  @override
  void close({bool force = false}) {}
}

/// The payload a backend that has since added `basketball` sends.
Map<String, Object?> _basketball() => {
  'kind': 'basketball',
  'points': 102,
  'quarters': [
    {'n': 1, 'score': 24},
    {'n': 2, 'score': 30},
  ],
};

Future<Portfolio> _portfolio(Object body) {
  final dio = Dio(BaseOptions(baseUrl: 'https://api.test'))
    ..httpClientAdapter = _CannedAdapter(body);
  return ApiClient(transport: DioTransport(dio)).portfolio.getPortfolio();
}

String _describe(Market market) => switch (market) {
  Football(:final goals) => 'football:$goals',
  Tennis(:final sets) => 'tennis:$sets',
  UnknownMarket(:final json) => 'unknown:${json['kind']}',
};

Future<void> main(List<String> args, SendPort port) async {
  final byName = <String, dynamic>{
    'home': {
      'kind': 'football',
      'goals': 2,
      'extension': 7,
      'details': [
        {'label': 'tag', 'extension': 42},
      ],
    },
    'additionalProperties': _basketball(),
  };
  final portfolio = await _portfolio({
    'byName': byName,
    'recursiveRows': [
      {
        'child': [<Object>[]],
      },
    ],
    'cats': {
      'tabby': [
        {'species': 'cat', 'extension': 7},
      ],
    },
    'measurements': {'large': 9007199254740993, 'fraction': 1.5, 'empty': null},
    'numberLists': {
      'a': [9007199254740993, 1.5, null],
    },
    'aliasNumbers': {'a': 9007199254740993},
    'decimalNumbers': {'a': 9007199254740993, 'b': 1.5},
    'integerNumbers': {'a': 1.0},
    'numberRegistries': {
      'first': {'large': 9007199254740993},
    },
    'customNumbers': {'a': 9007199254740993},
    'namedNumberEnums': {'a': 9007199254740993, 'b': 1.5},
    'numberEnums': {
      'a': [9007199254740993, 1.5, null],
    },
    'integerEnums': {'a': 1.0},
    'decimalRegistries': {
      'first': {'large': 9007199254740993},
    },
    'integerRegistries': {
      'first': {'a': 1.0},
    },
    'children': {
      'missing': null,
      'child': {
        'markets': [],
        'additionalProperties': 'declared',
        'extra': 'kept',
      },
    },
    'main': {'kind': 'tennis', 'sets': 3},
    'markets': [
      {'kind': 'football', 'goals': 2},
      _basketball(),
      {'kind': 'tennis', 'sets': 5},
    ],
  });

  final unknown = portfolio.markets[1] as UnknownMarket;
  final again = UnknownMarket(
    jsonDecode(jsonEncode(_basketball())) as Map<String, dynamic>,
  );

  // A payload without the discriminator is malformed, not new.
  Future<String> failure(Object body) async {
    try {
      await _portfolio(body);
      return 'decoded';
    } on DioException catch (e) {
      return e.error.runtimeType.toString();
    } on ApiDecodingException catch (e) {
      return 'decoding ${e.cause.runtimeType}';
    } catch (e) {
      return e.runtimeType.toString();
    }
  }

  final Map<String, Market> inlineMap = portfolio.byName!;
  final registry = Registry.fromJson(byName);
  final child = portfolio.children!['child']!;
  const cat = Cat(species: 'cat');
  final catA = Cat.fromJson({'species': 'cat', 'x': 1, 'y': 2});
  final catB = Cat.fromJson({'species': 'cat', 'y': 2, 'x': 1});
  final constructed = Portfolio(markets: [], rows: [inlineMap]);
  final List<Map<String, Market>>? typedRows = constructed.rows;
  port.send({
    'constructedRows': typedRows == null ? null : constructed.toJson()['rows'],
    'sameCatHash': catA == catB && {catA}.contains(catB),
    'constCatExtras': cat.additionalProperties,
    'emptyExtras': Portfolio(markets: []).additionalProperties2,
    'childDeclared': child.additionalProperties,
    'childExtras': child.additionalProperties2,
    'inlineMap': inlineMap.map((key, value) => MapEntry(key, _describe(value))),
    'registry': registry.additionalProperties.map(
      (key, value) => MapEntry(key, _describe(value)),
    ),
    'registryJson': registry.toJson(),
    'absentInlineMap': Portfolio.fromJson({'markets': []}).byName,
    'markets': [for (final m in portfolio.markets) _describe(m)],
    'main': _describe(portfolio.main!),
    'unknownJson': unknown.json,
    'roundTrip': portfolio.toJson(),
    'equalToCopy': unknown == again,
    'sameHash': unknown.hashCode == again.hashCode,
    'notEqualToOther':
        unknown ==
        UnknownMarket({'kind': 'basketball', 'points': 99, 'quarters': []}),
    'missingDiscriminator': await failure({
      'markets': [
        {'goals': 1},
      ],
    }),
    'nullDiscriminator': await failure({
      'markets': [
        {'kind': null},
      ],
    }),
  });
}

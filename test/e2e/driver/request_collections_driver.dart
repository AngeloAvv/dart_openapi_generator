import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:decimal/decimal.dart';
import 'package:dio/dio.dart';
import 'package:uuid/uuid_value.dart';

import 'generated/generated.dart';

class _Recorder implements HttpClientAdapter {
  final requests = <Object?>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancelFuture,
  ) async {
    if (stream == null) {
      requests.add({...options.uri.queryParameters});
      requests.add(options.headers['X-Dates']);
    } else {
      requests.add(options.contentType);
      requests.add(
        jsonDecode(utf8.decode(await stream.expand((b) => b).toList())),
      );
    }
    return ResponseBody.fromString('', 204);
  }

  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final recorder = _Recorder();
  final dio = Dio(BaseOptions(baseUrl: 'https://api.test'))
    ..httpClientAdapter = recorder;
  final client = ApiClient(transport: DioTransport(dio));
  final dates = {'from': DateTime.utc(2026, 1, 2)};
  final at = dates['from'];
  await client.events.listEvents(
    // Declared keys and others, at both levels.
    window: {
      'at': at,
      'since': at,
      'inner': {'at': at, 'label': 'x', 'since': at},
    },
    // A component around an inline schema is a class, also given as raw JSON.
    boxes: {
      'box': Box(at: at),
      'raw': {'at': at},
    },
    choices: {'c': Choice.darkRed, 'raw': 'blue'},
    dates: dates,
    colors: {'x': Color.darkRed},
    filter: dates,
    xDates: dates,
    nested: {
      'days': [dates],
    },
  );
  await client.events.addEvents([dates]);
  await client.pets.addPets([Pet(name: 'x')]);
  final totals = {
    'amount': Decimal.parse('1.25'),
    'day': dates['from'],
    'other': Decimal.parse('2.5'),
  };
  final owner = UuidValue.fromString('6ba7b810-9dad-11d1-80b4-00c04fd430c8');
  final fee = Decimal.parse('0.25');
  // The same composition, as a parameter and as a list item.
  final merged = ListLedgersMergedParameter(
    owner: owner,
    additionalProperties: {'fee': fee},
  );
  await client.ledgers.listLedgers(totals: totals, merged: merged);
  await client.ledgers.addLedgers([
    AddLedgersRequestItem(
      amount: Decimal.parse('1.25'),
      day: dates['from'],
      additionalProperties: {'other': Decimal.parse('2.5')},
    ),
  ]);
  await client.ledgers.mergeLedgers([
    MergeLedgersRequestItem(owner: owner, additionalProperties: {'fee': fee}),
  ]);
  await client.days.addDays([dates]);
  port.send(recorder.requests);
}

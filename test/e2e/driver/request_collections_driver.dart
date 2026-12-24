import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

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
  final client = ApiClient(dio: dio);
  final dates = {'from': DateTime.utc(2026, 1, 2)};
  await client.events.listEvents(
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
  port.send(recorder.requests);
}

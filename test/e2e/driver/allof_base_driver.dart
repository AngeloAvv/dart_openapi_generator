// Driver of test/e2e/allof_base_discriminator_e2e_test.dart. Not analyzed in
// place: the test copies it next to the code generated from
// allof_base_discriminator.yaml, then runs it in its own isolate. It decodes
// payloads typed as a base schema and reports which subtype came back.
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

ApiClient _client(Object body) => ApiClient(
  transport: DioTransport(
    Dio(BaseOptions(baseUrl: 'https://api.test'))
      ..httpClientAdapter = _CannedAdapter(body),
  ),
);

String _animal(Animal animal) => switch (animal) {
  Cat(:final kind, :final meows) => 'cat:$kind:$meows',
  Dog(:final kind, :final barks) => 'dog:$kind:$barks',
  Bird(:final kind) => 'bird:$kind',
  _ => 'other:${animal.runtimeType}',
};

String _vehicle(Vehicle vehicle) => switch (vehicle) {
  Car(:final type, :final doors) => 'car:$type:$doors',
  Bike(:final type, :final gears) => 'bike:$type:$gears',
  _ => 'other:${vehicle.runtimeType}',
};

Future<String> _failure(Object body) async {
  try {
    await _client(body).animals.getAnimal('1');
    return 'decoded';
  } on DioException catch (e) {
    return e.error.runtimeType.toString();
  } on ApiDecodingException catch (e) {
    return 'decoding ${e.cause.runtimeType}';
  } catch (e) {
    return e.runtimeType.toString();
  }
}

Future<void> main(List<String> args, SendPort port) async {
  final cat = await _client({
    'kind': 'cat',
    'meows': true,
  }).animals.getAnimal('1');
  final dog = await _client({
    'kind': 'dog',
    'barks': false,
  }).animals.getAnimal('2');
  final bird = await _client({'kind': 'bird'}).animals.getAnimal('5');
  final car = await _client({
    'type': 'Car',
    'doors': 4,
  }).vehicles.getVehicle('3');
  final bike = await _client({
    'type': 'Bike',
    'gears': 21,
  }).vehicles.getVehicle('4');

  port.send({
    'cat': _animal(cat),
    'dog': _animal(dog),
    'bird': _animal(bird),
    'car': _vehicle(car),
    'bike': _vehicle(bike),
    'catJson': cat.toJson(),
    'subtypeAlone': Cat.fromJson({'kind': 'cat', 'meows': true}).meows,
    'unknown': await _failure({'kind': 'fish'}),
    'base': await _failure({'kind': 'base'}),
    'missing': await _failure({'meows': true}),
  });
}

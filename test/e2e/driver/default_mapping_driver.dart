// Driver of test/e2e/discriminator_default_mapping_e2e_test.dart. Not analyzed
// in place: the test copies it next to the code generated from
// discriminator_default_mapping.yaml (in lenient mode), then runs it in its own
// isolate. It decodes payloads whose discriminator is unmapped or missing and
// sends what it found back to the test.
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

Future<Scene> _scene(Object body) {
  final dio = Dio(BaseOptions(baseUrl: 'https://api.test'))
    ..httpClientAdapter = _CannedAdapter(body);
  return ApiClient(transport: DioTransport(dio)).scene.getScene();
}

// An exhaustive switch: it only compiles when no `Unknown` variant exists.
String _shape(Shape shape) => switch (shape) {
  Circle(:final radius) => 'circle:$radius',
  Square(:final side) => 'square:$side',
  GenericShape(:final kind, :final label) => 'generic:$kind:$label',
};

String _animal(Animal animal) => switch (animal) {
  Dog(:final barks) => 'dog:$barks',
  Cat(:final lives) => 'cat:$lives',
  OtherAnimal(:final kind, :final species) => 'other:$kind:$species',
};

Future<String> _error(Object body) async {
  try {
    await _scene(body);
    return 'none';
  } on Object catch (e) {
    return e.runtimeType.toString();
  }
}

Future<void> main(List<String> args, SendPort port) async {
  final scene = await _scene({
    'shapes': [
      {'kind': 'circle', 'radius': 2},
      {'kind': 'hexagon', 'label': 'six'},
      {'label': 'no kind'},
      {'kind': null, 'label': 'null kind'},
      {'kind': 'square', 'side': 4},
    ],
    'animals': [
      {'kind': 'dog', 'barks': true},
      {'kind': 'cat', 'lives': 9},
      {'kind': 'ferret', 'species': 'mustelid'},
      {'species': 'unknown'},
    ],
  });

  port.send({
    'shapes': scene.shapes.map(_shape).toList(),
    'animals': scene.animals.map(_animal).toList(),
    'defaultIsTypedAsOther': scene.animals[2] is OtherAnimal,
    'roundTrip': scene.toJson(),
  });
}

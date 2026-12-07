// Driver of test/e2e/any_of_e2e_test.dart. Not analyzed in place: the test
// copies it next to the code generated from `any_of.yaml`, then runs it in its
// own isolate. It decodes canned payloads with the generated models, and calls
// the generated client through a Dio that answers with canned bodies, then
// sends back what each one decoded to.
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'any_of/generated.dart';

/// Answers each request with the canned JSON body of its path.
class _CannedAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    jsonEncode(_answers[options.uri.path]),
    200,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );

  @override
  void close({bool force = false}) {}
}

const _answers = <String, Object?>{
  '/readings/1': {'id': 1, 'kind': null, 'device': null, 'note': null},
  '/readings/2': null,
  '/devices': [
    {'serial': 'a'},
    null,
  ],
  '/devices/primary': null,
  '/readings/latest': null,
  '/notes/today': {'text': 'hi'},
  '/devices/spare': null,
};

Future<void> main(List<String> args, SendPort port) async {
  final api = DefaultApi(
    Dio(BaseOptions(baseUrl: 'https://api.test'))
      ..httpClientAdapter = _CannedAdapter(),
  );

  String describe(ListReadingsResponse response) => switch (response) {
    ListReadingsResponseReadingList(:final value) => 'readings:${value.length}',
    ListReadingsResponseReadingSummaryList(:final value) =>
      'summaries:${value.map((s) => s.count).join(',')}',
  };

  final withNulls = Reading.fromJson({
    'id': 1,
    'kind': null,
    'device': null,
    'note': null,
  });
  final withValues = Reading.fromJson({
    'id': 2,
    'kind': 'weight',
    'device': {'serial': 'abc'},
    'note': 'after breakfast',
  });

  final pairing = Pairing.fromJson({
    'slots': [
      {'serial': 'x'},
      null,
    ],
    'labels': ['kitchen', null],
    'backup': null,
  });
  final rooms = Rooms.fromJson({
    'additionalProperties': {
      'hall': {'serial': 'h'},
      'attic': null,
    },
  });
  Map<String, Object?> measurement(Map<String, Object?> json) {
    final m = Measurement.fromJson(json);
    // Typed locals: the test only compiles if these are the generated types.
    final num? value = m.value;
    final List<num> samples = m.samples;
    final num? typeArray = m.typeArray;
    final Score? score = m.score;
    final IntOrDevice? source = m.source;
    final Object? owner = m.owner;
    final Owner? holder = m.holder;
    return {
      'value': '$value:${value.runtimeType}',
      'samples': samples.map((s) => '$s:${s.runtimeType}').toList(),
      'typeArray': '$typeArray',
      'score': '$score',
      'source': switch (source) {
        IntOrDeviceInt(:final value) => 'int:$value',
        // A `$ref` branch is the component itself, implementing the union.
        Device(:final serial) => 'device:$serial',
        null => 'null',
      },
      'owner': '$owner',
      'holder': switch (holder) {
        Device(:final serial) => 'device:$serial',
        OwnerString(:final value) => 'string:$value',
        null => 'null',
      },
      'toJson': m.toJson(),
    };
  }

  final Reading? found = await api.getReading(1);
  final Reading? deleted = await api.getReading(2);
  final List<Device?> devices = await api.listDevices();
  final Device? primary = await api.getPrimaryDevice();
  final GetLatestReadingResponse? latest = await api.getLatestReading();
  final GetTodayNoteResponse? note = await api.getTodayNote();
  final List<Device>? spare = await api.listSpareDevices();

  String animal(Map<String, Object?> json) => switch (Animal.fromJson(json)) {
    Cat(:final lives) => 'cat:$lives',
    Dog(:final good) => 'dog:$good',
    UnknownAnimal(:final json) => 'unknown:${json['kind']}',
  };

  port.send({
    'animals': [
      animal({'kind': 'cat', 'lives': 9}),
      animal({'kind': 'dog', 'good': true}),
      animal({'kind': 'fish', 'fins': 2}),
    ],
    'measurementInts': measurement({
      'value': 1,
      'samples': [2, 2.5],
      'typeArray': 3,
      'score': 4,
      'source': 5,
      'owner': 'me',
      'holder': 'me',
    }),
    'measurementDoubles': measurement({
      'value': 1.5,
      'samples': <Object>[],
      'typeArray': 3.5,
      'score': 4.5,
      'source': {'serial': 'd'},
      'owner': {'serial': 'o'},
      'holder': {'serial': 'o'},
    }),
    'measurementNulls': measurement({
      'value': null,
      'samples': <Object>[],
      'typeArray': null,
      'score': null,
      'source': null,
      'owner': null,
      'holder': null,
    }),
    'slots': pairing.slots.map((d) => d?.serial).toList(),
    'labels': pairing.labels,
    'backup': pairing.backup?.serial,
    'pairingToJson': pairing.toJson(),
    'rooms': rooms.additionalProperties.map((k, v) => MapEntry(k, v?.serial)),
    'roomsToJson': rooms.toJson(),
    'found': found?.id,
    'deleted': deleted == null,
    'devices': devices.map((d) => d?.serial).toList(),
    'primary': primary == null,
    'latest': latest == null,
    'todayNote': note?.text,
    'spare': spare == null,
    'nullDevice': withNulls.device == null,
    'nullNote': withNulls.note == null,
    'nullKind': withNulls.kind == null,
    'device': withValues.device?.serial,
    'note': withValues.note,
    'kind': withValues.kind,
    'roundTrip': withValues.toJson(),
    'readings': describe(
      ListReadingsResponse.fromJson([
        {'id': 3, 'kind': null, 'device': null, 'note': null},
      ]),
    ),
    'summaries': describe(
      ListReadingsResponse.fromJson([
        {'count': 4},
        {'count': 5},
      ]),
    ),
    'summariesToJson':
        ListReadingsResponse.fromJson([
          {'count': 6},
        ]).toJson(),
  });
}

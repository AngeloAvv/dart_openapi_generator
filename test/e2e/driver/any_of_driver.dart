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

/// Answers each request with the canned JSON body of its path, and records
/// the bodies sent.
class _CannedAdapter implements HttpClientAdapter {
  final sent = <String, String>{};
  final sentTypes = <String, String?>{};

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (requestStream != null) {
      final body = BytesBuilder();
      await for (final chunk in requestStream) {
        body.add(chunk);
      }
      sentTypes['${options.method} ${options.uri.path}'] = options.contentType;
      sent['${options.method} ${options.uri.path}'] = utf8.decode(
        body.takeBytes(),
      );
    }
    return ResponseBody.fromString(
      jsonEncode(_answers[options.uri.path]),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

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
  '/matrix': [
    ['2026-01-02T03:04:05.000Z', null],
    null,
  ],
  '/devices/primary': null,
  '/readings/latest': null,
  '/notes/today': {'text': 'hi'},
  '/devices/spare': null,
  '/notes/latest-text': null,
  '/scores/top': 7,
  '/labels': ['a', null],
  '/names/current': 'ada',
  '/nothing': null,
};

Future<void> main(List<String> args, SendPort port) async {
  final adapter = _CannedAdapter();
  final api = DefaultApi(
    DioTransport(
      Dio(BaseOptions(baseUrl: 'https://api.test', contentType: 'text/plain'))
        ..httpClientAdapter = adapter,
    ),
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

  final List<List<DateTime?>?>? matrix = await api.getMatrix();
  await api.updateDevice(null);
  final pairing = Pairing.fromJson({
    'matrix': _answers['/matrix'],
    'slots': [
      {'serial': 'x'},
      null,
    ],
    'labels': ['kitchen', null],
    'backup': null,
  });
  final badge = Badge.fromJson({'serial': 'b1', 'level': 2});
  final petBadge = PetBadge.fromJson({'kind': 'cat', 'level': 3});
  final stamps = Stamps.fromJson({
    'start': '2026-01-02T03:04:05.000Z',
    'end': null,
  });
  final rooms = Rooms.fromJson({
    'home': 'A',
    'hall': {'serial': 'h'},
    'attic': null,
  });
  Map<String, Object?> measurement(Map<String, Object?> json) {
    final m = Measurement.fromJson(json);
    // Typed locals: the test only compiles if these are the generated types.
    final num? value = m.value;
    final List<num> samples = m.samples;
    final num? typeArray = m.typeArray;
    final Score? score = m.score;
    final IntOrDevice? source = m.source;
    final MeasurementOwner? owner = m.owner;
    final Owner? holder = m.holder;
    // Typed locals: the driver only compiles if these are the generated types.
    final Tag? tag = m.tag;
    final Tag tagCopy = m.tagCopy;
    final List<Tag?> tags = m.tags;
    final num? scoreCopy = m.scoreCopy;
    final List<num?> scores = m.scores;
    final num? oneOfNum = m.oneOfNum;
    String describeTag(Tag? t) => switch (t) {
      TagString(:final value) => 'string:$value',
      Device(:final serial) => 'device:$serial',
      null => 'null',
    };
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
      'owner': switch (owner) {
        Device(:final serial) => 'device:$serial',
        MeasurementOwnerString(:final value) => value,
        null => 'null',
      },
      'holder': switch (holder) {
        Device(:final serial) => 'device:$serial',
        OwnerString(:final value) => 'string:$value',
        null => 'null',
      },
      'tag': describeTag(tag),
      'tagCopy': describeTag(tagCopy),
      'tags': tags.map(describeTag).toList(),
      'scoreCopy': '$scoreCopy',
      'scores': '$scores',
      'oneOfNum': '$oneOfNum',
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
  final String? latestText = await api.getLatestNoteText();
  final num? top = await api.getTopScore();
  await api.postScore(2.5);
  final List<String?> labels = await api.listLabels();
  await api.postNoteText('say "hi"');
  await api.postMaybeCount(null);
  await api.postLabels(['a', null]);
  await api.postFlag(true);
  final String currentName = await api.getCurrentName();
  await api.getNothing();
  final names = Names.fromJson({
    'current': 'ada',
    'past': ['bob'],
  });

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
      'tag': 'red',
      'tagCopy': {'serial': 't'},
      'tags': ['blue', null],
      'scoreCopy': 2,
      'scores': [1, 1.5],
      'oneOfNum': 3,
    }),
    'measurementDoubles': measurement({
      'value': 1.5,
      'samples': <Object>[],
      'typeArray': 3.5,
      'score': 4.5,
      'source': {'serial': 'd'},
      'owner': {'serial': 'o'},
      'holder': {'serial': 'o'},
      'tag': {'serial': 't'},
      'tagCopy': 'green',
      'tags': <Object>[],
      'scoreCopy': 2.5,
      'scores': <Object>[],
      'oneOfNum': 3.5,
    }),
    'measurementNulls': measurement({
      'value': null,
      'samples': <Object>[],
      'typeArray': null,
      'score': null,
      'source': null,
      'owner': null,
      'holder': null,
      'tag': null,
      'tagCopy': 'x',
      'tags': <Object>[],
      'scoreCopy': 0,
      'scores': <Object>[],
      'oneOfNum': null,
    }),
    'slots': pairing.slots.map((d) => d?.serial).toList(),
    'labels': pairing.labels,
    'backup': pairing.backup?.serial,
    'matrix': matrix?.first?.first?.year,
    'updated': adapter.sent['POST /devices/update'],
    'pairingToJson': pairing.toJson(),
    'rooms': rooms.additionalProperties.map((k, v) => MapEntry(k, v?.serial)),
    'roomsToJson': rooms.toJson(),
    'stampsToJson': stamps.toJson(),
    'badge': badge.toJson(),
    'petBadge': petBadge.toJson(),
    'found': found?.id,
    'deleted': deleted == null,
    'devices': devices.map((d) => d?.serial).toList(),
    'primary': primary == null,
    'latest': latest == null,
    'todayNote': note?.text,
    'spare': spare == null,
    'latestText': latestText == null,
    'top': '$top',
    'postedScore': adapter.sent['POST /scores/top'],
    'labelList': labels,
    'sentBodies': {
      for (final key in [
        'POST /scores/top',
        'POST /notes/text',
        'POST /counts/maybe',
        'POST /labels/bulk',
        'POST /flags',
      ])
        key: [adapter.sentTypes[key], adapter.sent[key]],
    },
    'currentName': currentName,
    'names': [names.current, names.past, names.toJson()],
    'nullDevice': withNulls.device == null,
    'nullNote': withNulls.note == null,
    'nullKind': withNulls.kind == null,
    'device': withValues.device?.serial,
    'note': withValues.note,
    'kind': withValues.kind?.toJson(),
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

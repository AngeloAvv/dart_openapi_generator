// Driver of test/e2e/any_of_e2e_test.dart. Not analyzed in place: the test
// copies it next to the code generated from `any_of.yaml`, then runs it in its
// own isolate. It decodes canned payloads with the generated models and sends
// back what each one decoded to.
import 'dart:isolate';

import 'any_of/generated.dart';

void main(List<String> args, SendPort port) {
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

  port.send({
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

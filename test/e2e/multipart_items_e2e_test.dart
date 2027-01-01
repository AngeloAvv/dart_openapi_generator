import 'package:dart_openapi_generator/src/date_time_converter.dart';
import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

void main() {
  for (final converter in DateTimeConverter.values) {
    test(
      'multipart skips null items and converts nested dates with $converter',
      () async {
        final generated = await generateFixture(
          'multipart_items.yaml',
          dateTimeConverter: converter,
        );
        final result = await runGeneratedSource(generated.files, r"""
import 'dart:convert';
import 'dart:isolate';
import 'package:dio/dio.dart';
import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) async {
    final form = options.data as FormData;
    final part = form.files.single.value;
    port.send([
      for (final field in form.fields) field.value,
      part.contentType?.mimeType,
      jsonDecode(utf8.decode(await part.finalize().expand((b) => b).toList())),
    ]);
    handler.resolve(Response(requestOptions: options, statusCode: 204));
  }));
  final day = DateTime.utc(2026, 1, 2);
  await ApiClient(transport: DioTransport(dio)).slots.sendSlots(
    SendSlotsRequest(tags: ['a', null], dates: [null, day], slots: [[day]]),
  );
}
""");
        final day = DateTime.utc(2026, 1, 2);
        final wire =
            converter == DateTimeConverter.iso8601
                ? day.toIso8601String()
                : day.millisecondsSinceEpoch;
        expect(result, [
          'a',
          wire.toString(),
          'application/json',
          [wire],
        ]);
      },
    );
  }
}

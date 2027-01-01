// Driver of test/e2e/read_write_only_e2e_test.dart. Not analyzed in place: the
// test copies it next to the code generated from `read_write_only.yaml`, then
// runs it in its own isolate.
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'generated/generated.dart';

/// Answers every request with an empty 204 and records the multipart parts.
class _Adapter implements HttpClientAdapter {
  final fileParts = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.data case final FormData data) {
      fileParts.addAll(data.files.map((e) => e.key));
    }
    return ResponseBody.fromString('', 204);
  }

  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final results = <String, Object?>{};

  // A readOnly property is not supplied by the caller and is never sent.
  final request = User(email: 'a@example.com', password: 's3cret');
  results['request json'] = request.toJson();

  // The response carries the readOnly id and no writeOnly password.
  final response = User.fromJson({'id': '1', 'email': 'a@example.com'});
  results['response id'] = response.id;
  results['response password'] = response.password;

  // Even when the server echoes a readOnly property it is not sent back.
  results['round trip json'] =
      User(id: '1', email: 'a@example.com', password: 'x').toJson();

  // A decoded response, which lacks the password, can still be copied.
  results['copy password'] = response.copyWith(email: 'b@example.com').password;

  // A required writeOnly binary property is a nullable field of the body: the
  // multipart encoder still sends it.
  final adapter = _Adapter();
  final dio = Dio(BaseOptions(baseUrl: 'https://api.example.com'))
    ..httpClientAdapter = adapter;
  await ApiClient(transport: DioTransport(dio)).attachments.uploadAttachment(
    AttachmentUpload(
      name: 'n',
      file: ApiMultipartFile.fromBytes([1, 2, 3], filename: 'a.bin'),
    ),
  );
  results['file parts'] = adapter.fileParts;

  // A required readOnly property is optional to build but required to decode,
  // which is what lets a oneOf tell its branches apart.
  results['success'] =
      Result.fromJson({'id': '1', 'revision': 'r'}).runtimeType.toString();
  results['failure'] =
      Result.fromJson({'error': 'denied'}).runtimeType.toString();
  String missing;
  try {
    Success.fromJson({'id': '1'});
    missing = 'decoded';
  } on ArgumentError {
    missing = 'threw';
  }
  results['missing readOnly'] = missing;

  port.send(results);
}

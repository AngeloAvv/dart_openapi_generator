// Driver of test/e2e/reference_wrappers_e2e_test.dart. Copied next to the code
// generated from reference_wrappers.yaml, with each HTTP client in turn, and
// run in its own isolate against a local server.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:decimal/decimal.dart';
import 'package:uuid/uuid_value.dart';

import 'generated/generated.dart';

/// What the last request sent.
late Map<String, Object?> sent;
int status = 204;
String body = '';

Future<void> main(List<String> args, SendPort port) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final text = await utf8.decodeStream(request);
    final type = request.headers.value('content-type') ?? '';
    final boundary = RegExp('boundary=(.*)').firstMatch(type)?.group(1);
    sent = {
      // The first segment only names the form of the reference.
      'path': request.uri.pathSegments.skip(1).join('/'),
      // A required nullable parameter is added after the others.
      'query': request.uri.query.split('&')..sort(),
      'headers': [
        for (final name in const ['code', 'day', 'blob', 'tags', 'sort'])
          request.headers.value('x-$name'),
        request.headers.value('cookie'),
      ],
      if (boundary != null)
        'parts': [
          for (final part in text.split('--$boundary'))
            if (part.contains('\r\n\r\n')) part.trim(),
        ],
    };
    final response = request.response..statusCode = status;
    response.headers.set('content-type', 'application/json');
    response.write(body);
    await response.close();
  });
  final client = ApiClient(baseUrl: 'http://127.0.0.1:${server.port}');
  final api = client.items;
  final out = <String, Object?>{};

  Future<Object?> capture(Future<void> Function() call) async {
    await call();
    return sent;
  }

  final id = UuidValue.fromString('6f9619ff-8b86-4d01-b42d-00cf4fc964ff');
  final day = DateTime.utc(2026, 1, 2);
  final moment = DateTime.utc(2026, 1, 2, 3, 4, 5);
  final amount = Decimal.parse('12.50');
  final link = Uri.parse('https://example.com/a b');
  final bytes = Uint8List.fromList([251, 255, 254]);
  const tags = ['a', 'b'];
  ApiMultipartFile file(String name) =>
      ApiMultipartFile.fromBytes(utf8.encode(name), filename: name);

  out['plain parameters'] = await capture(
    () => api.plainParameters(
      id,
      code: 'x y',
      count: 2,
      ratio: 1.5,
      flag: true,
      day: day,
      moment: moment,
      id2: id,
      amount: amount,
      link: link,
      blob: bytes,
      tags: tags,
      sort: Sort.desc,
      xCode: 'h',
      xDay: day,
      xBlob: bytes,
      xTags: tags,
      xSort: Sort.asc,
      cCode: 'c',
      cAmount: amount,
      must: 'm',
      filter: day,
    ),
  );
  out['allOf parameters'] = await capture(
    () => api.allOfParameters(
      id,
      code: 'x y',
      count: 2,
      ratio: 1.5,
      flag: true,
      day: day,
      moment: moment,
      id2: id,
      amount: amount,
      link: link,
      blob: bytes,
      tags: tags,
      sort: Sort.desc,
      xCode: 'h',
      xDay: day,
      xBlob: bytes,
      xTags: tags,
      xSort: Sort.asc,
      cCode: 'c',
      cAmount: amount,
      must: 'm',
      filter: day,
    ),
  );
  out['anyOf parameters'] = await capture(
    () => api.anyOfParameters(
      id,
      code: 'x y',
      count: 2,
      ratio: 1.5,
      flag: true,
      day: day,
      moment: moment,
      id2: id,
      amount: amount,
      link: link,
      blob: bytes,
      tags: tags,
      sort: Sort.desc,
      xCode: 'h',
      xDay: day,
      xBlob: bytes,
      xTags: tags,
      xSort: Sort.asc,
      cCode: 'c',
      cAmount: amount,
      must: 'm',
      filter: day,
    ),
  );
  out['nothing'] = await capture(() => api.anyOfParameters(id, must: null));

  out['plain form'] = await capture(
    () => api.plainForm(
      PlainFormRequest(
        code: 'x',
        count: 2,
        ratio: 1.5,
        flag: true,
        day: day,
        moment: moment,
        id: id,
        amount: amount,
        link: link,
        blob: bytes,
        tags: tags,
        sort: Sort.desc,
        typed: 't',
        box: Box(label: 'l'),
        file: file('a.bin'),
        files: [file('b.bin'), file('c.bin')],
        uploads: [file('d.bin'), file('e.bin')],
      ),
    ),
  );
  out['allOf form'] = await capture(
    () => api.allOfForm(
      AllOfFormRequest(
        code: 'x',
        count: 2,
        ratio: 1.5,
        flag: true,
        day: day,
        moment: moment,
        id: id,
        amount: amount,
        link: link,
        blob: bytes,
        tags: tags,
        sort: Sort.desc,
        typed: 't',
        box: Box(label: 'l'),
        file: file('a.bin'),
        files: [file('b.bin'), file('c.bin')],
        uploads: [file('d.bin'), file('e.bin')],
      ),
    ),
  );
  out['anyOf form'] = await capture(
    () => api.anyOfForm(
      AnyOfFormRequest(
        code: 'x',
        count: 2,
        ratio: 1.5,
        flag: true,
        day: day,
        moment: moment,
        id: id,
        amount: amount,
        link: link,
        blob: bytes,
        tags: tags,
        sort: Sort.desc,
        typed: 't',
        box: Box(label: 'l'),
        file: file('a.bin'),
        files: [file('b.bin'), file('c.bin')],
        uploads: [file('d.bin'), file('e.bin')],
      ),
    ),
  );
  out['empty form'] = await capture(() => api.anyOfForm(AnyOfFormRequest()));

  status = 201;
  body = '"note"';
  out['note'] = await client.notes.addNote();
  body = '';
  out['empty note'] = await client.notes.addNote();

  await server.close(force: true);
  port.send(out);
}

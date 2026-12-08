import 'dart:io';
import 'dart:isolate';

import 'package:dart_openapi_generator/src/date_type.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixtures.dart';

/// Compiles and runs the code generated from `date_uri_formats.yaml` with both
/// `date_type` values (see `driver/date_uri_driver.dart`).
void main() {
  late Map<String, Object?> results;

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('date_uri_e2e');
    addTearDown(() => dir.delete(recursive: true));

    for (final (folder, dateType) in [
      ('dt', DateType.dateTime),
      ('str', DateType.string),
    ]) {
      final generated = await generateFixture(
        'date_uri_formats.yaml',
        dateType: dateType,
      );
      for (final MapEntry(:key, :value) in generated.files.entries) {
        File(p.join(dir.path, folder, key))
          ..createSync(recursive: true)
          ..writeAsStringSync(value);
      }
    }
    final driver = p.join(p.dirname(await fixturePath('')), 'e2e', 'driver');
    final main = File(
      p.join(driver, 'date_uri_driver.dart'),
    ).copySync(p.join(dir.path, 'main.dart'));

    final port = ReceivePort();
    final errors = ReceivePort();
    await Isolate.spawnUri(
      main.uri,
      const [],
      port.sendPort,
      packageConfig: await Isolate.packageConfig,
      onError: errors.sendPort,
    );
    final message = await Future.any([
      port.first,
      errors.first.then((error) => throw StateError('Driver failed: $error')),
    ]);
    port.close();
    errors.close();
    results = Map<String, Object?>.from(message as Map);
  });

  group('date_type: date_time', () {
    test('format: date decodes to a DateTime at UTC midnight', () {
      expect(results['dt day'], '2024-03-09T00:00:00.000Z');
      expect(results['dt day utc'], isTrue);
      expect(results['dt birthday'], '1815-12-10T00:00:00.000Z');
    });

    test('format: date decodes in lists', () {
      expect(results['dt holidays'], [
        '2024-12-25T00:00:00.000Z',
        '2025-01-01T00:00:00.000Z',
      ]);
    });

    test('date-time keeps its own handling', () {
      expect(results['dt at'], '2024-03-09T10:30:00.000Z');
    });

    test('format: uri and uri-reference decode to a Uri', () {
      expect(results['dt link'], 'https://example.com/a?b=c');
      expect(results['dt link host'], 'example.com');
      expect(results['dt alternate'], '/relative/path');
      expect(results['dt mirrors'], ['example.com', 'example.org']);
    });

    test('a oneOf branch of format date is a DateTime wrapper', () {
      expect(results['dt moment'], 'MomentDate');
      expect(results['dt moment json'], '2024-05-01');
    });

    test('dates are written as yyyy-MM-dd, uris as strings', () {
      expect(results['dt json'], {
        'day': '2024-03-09',
        'link': 'https://example.com/a?b=c',
        'alternate': '/relative/path',
        'at': '2024-03-09T10:30:00.000Z',
        'birthday': '1815-12-10',
        'holidays': ['2024-12-25', '2025-01-01'],
        'mirrors': ['https://example.com/m1', 'https://example.org/m2'],
      });
      expect(results['dt equal'], isTrue);
    });

    test('path and query parameters are serialized', () {
      final request = (results['requests'] as List).first as Map;
      expect(request['path'], '/events/2024-03-09');
      expect(request['query'], {
        'since': '2024-01-02',
        'callback': 'https://example.com/cb',
      });
    });
  });

  group('date_type: string', () {
    test('format: date stays a String, uri is still a Uri', () {
      expect(results['str day'], '2024-03-09');
      expect(results['str birthday'], '1815-12-10');
      expect(results['str holidays'], ['2024-12-25', '2025-01-01']);
      expect(results['str link host'], 'example.com');
      expect(results['str at'], '2024-03-09T10:30:00.000Z');
    });

    test('the body is written as it was read', () {
      final json = results['str json'] as Map;
      expect(json['day'], '2024-03-09');
      expect(json['holidays'], ['2024-12-25', '2025-01-01']);
      expect(json['link'], 'https://example.com/a?b=c');
    });

    test('parameters of format date are Strings', () {
      final request = (results['requests'] as List).last as Map;
      expect(request['path'], '/events/2024-03-09');
      expect(request['query'], containsPair('since', '2024-01-02'));
    });
  });
}

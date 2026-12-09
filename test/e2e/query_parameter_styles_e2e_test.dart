import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixtures.dart';

/// Runs the code generated from `query_parameter_styles.yaml` against a
/// recording Dio adapter (see `driver/query_driver.dart`) and checks the query
/// string each `style`/`explode` combination puts on the wire.
void main() {
  late List<String> queries;
  List<String> pairs(String query) => query.split('&');

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('query_styles_e2e');
    addTearDown(() => dir.delete(recursive: true));

    final generated = await generateFixture('query_parameter_styles.yaml');
    for (final MapEntry(:key, :value) in generated.files.entries) {
      File(p.join(dir.path, key))
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
    }
    final driver = p.join(p.dirname(await fixturePath('')), 'e2e', 'driver');
    final main = File(
      p.join(driver, 'query_driver.dart'),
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
    queries = List<String>.from(message as List);
  });

  test('a default array is exploded: ids=1&ids=2', () {
    expect(queries[0], 'page=1&ids=1&ids=2');
  });

  test('form without explode joins with commas: ids=1,2', () {
    expect(queries[1], 'page=1&csvIds=1,2');
  });

  test('spaceDelimited joins with an encoded space', () {
    expect(queries[2], 'page=1&ssv=a%20b');
  });

  test('pipeDelimited joins with pipes', () {
    expect(queries[3], 'page=1&tags=a%7Cb');
  });

  test('enum and date-time items are written as their wire value', () {
    expect(queries[4], 'page=1&kinds=a,b');
    expect(queries[5], 'page=1&since=2026-01-02T00%3A00%3A00.000Z');
  });

  test('a form object is exploded into top-level keys', () {
    expect(pairs(queries[6]), unorderedEquals(['page=1', 'name=x', 'min=1']));
  });

  test('absent object properties are left out', () {
    expect(pairs(queries[7]), unorderedEquals(['page=1', 'name=x']));
  });

  test('form without explode flattens an object: filter=name,x,min,1', () {
    final csv = queries[8].split('&').last;
    expect(csv, anyOf('csvFilter=name,x,min,1', 'csvFilter=min,1,name,x'));
  });

  test('deepObject brackets each property', () {
    expect(
      pairs(queries[9]),
      unorderedEquals(['page=1', 'deep%5Bname%5D=x', 'deep%5Bmin%5D=1']),
    );
  });

  test('omitted optional parameters send nothing', () {
    expect(queries[10], 'page=1');
  });

  test('a style that does not apply to query is sent as an exploded form', () {
    expect(queries[11], 'page=1&simpleIds=1&simpleIds=2');
  });

  test('nullable items are typed and kept', () {
    expect(queries[12], startsWith('page=1&maybeIds=1'));
    expect(queries[13], startsWith('page=1&maybeKinds=a,'));
  });

  test('a union of primitives is sent as its value', () {
    expect(queries[14], 'page=1&code=7');
  });

  test('a union of objects is exploded like an object', () {
    expect(queries[15], 'page=1&side=3');
  });

  test('an allOf alias of an enum is sent as its value', () {
    expect(queries[16], 'page=1&maybeKind=b');
  });

  test('nested allOf wrappers of an enum are sent as its value', () {
    expect(queries[17], 'page=1&deepKind=a');
  });

  test('an exploded array ignores the list format of Dio', () {
    expect(queries[18], 'page=1&ids=1&ids=2');
  });
}

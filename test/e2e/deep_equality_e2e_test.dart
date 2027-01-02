import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

void main() {
  test('nested collections compare by value regardless of map order', () async {
    final generated = await generateFixture('inline_maps.yaml');
    expect(
      await runGeneratedSource(generated.files, r"""
import 'dart:isolate';
import 'generated/generated.dart';

void main(List<String> args, SendPort port) {
  Config read(int id, {bool reverse = false}) => Config.fromJson({
    'history': [{'a': {'id': id}}],
    'groups': {'g': reverse ? {'x': {'id': 2}, 'y': {'id': 4}} : {'y': {'id': 4}, 'x': {'id': 2}}},
  });
  final a = read(1);
  final b = read(1, reverse: true);
  port.send([a == b, a.hashCode == b.hashCode, a == read(3)]);
}
"""),
      [true, true, false],
    );
  });

  test('a list behind a reference wrapper compares by value', () async {
    final generated = await generateFixture('reference_wrappers.yaml');
    expect(
      await runGeneratedSource(generated.files, r"""
import 'dart:isolate';
import 'generated/generated.dart';

void main(List<String> args, SendPort port) {
  Labels read(String property, String tag) => Labels.fromJson({
    property: [tag],
  });
  port.send([
    for (final property in ['plain', 'all', 'any'])
      [
        read(property, 'a') == read(property, 'a'),
        read(property, 'a').hashCode == read(property, 'a').hashCode,
        read(property, 'a') == read(property, 'b'),
      ],
  ]);
}
"""),
      List.filled(3, [true, true, false]),
    );
  });
}

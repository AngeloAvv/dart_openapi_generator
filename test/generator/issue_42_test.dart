import 'package:dart_openapi_generator/src/model/openapi_parse_exception.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';

void main() {
  late String sources;

  setUpAll(() async {
    final generated = await generateFixture('issue_42.json');
    sources = generated.files.values.join('\n');
  });

  test('generates an array without items as a list of anything', () {
    expect(sources, contains('final List<Object?>? items'));
  });

  test('documents the positions of a tuple', () {
    expect(sources, contains('final List<Object?>? tuple'));
    expect(sources, contains('tuple positions string, integer'));
    expect(sources, contains('/// A point.\n///\n'));
    expect(sources, contains('/// Tuple positions: number, number.'));
  });

  test('types a tuple whose elements all share a type', () {
    expect(sources, contains('final List<double>? closed'));
    expect(sources, contains('final List<double>? bounded'));
    expect(sources, contains('final List<String>? trailing'));
    expect(sources, contains('typedef Point = List<double>;'));
  });

  test('keeps a tuple untyped when trailing elements can differ', () {
    expect(sources, contains('final List<Object?>? open'));
    expect(sources, contains('final List<Object?>? mixedTrailing'));
    expect(sources, contains('final List<Object?>? constOpen'));
    expect(sources, contains('final List<Object?>? boundedPositions'));
    expect(sources, contains('final List<Object?>? untypedPosition'));
  });

  test('keeps the codec the elements share', () {
    expect(sources, contains('final List<DateTime>? constDates'));
    expect(sources, contains('final List<DateTime>? unreachablePosition'));
    expect(sources, contains('final List<List<DateTime>>? nestedDates'));
    expect(sources, contains('final List<String>? plainFormat'));
    expect(sources, contains('final List<List<DateTime>>? nestedBounded'));
  });

  test('does not read an untyped schema with only prefixItems as an array', () {
    for (final name in [
      'implicitObject',
      'patternObject',
      'requiredObject',
      'implicitTuple',
    ]) {
      expect(sources, contains(name));
      expect(sources, isNot(matches('List<[^>]*>\\?? $name')));
    }
    expect(sources, contains('final Map<String, String>? implicitMap'));
  });

  test('rejects items that are not a schema', () {
    expect(
      generateFixture('issue_42_bad_items.json'),
      throwsA(
        isA<OpenApiParseException>().having(
          (e) => e.toString(),
          'message',
          contains('must be a schema'),
        ),
      ),
    );
  });

  test('rejects an array without items in OpenAPI 3.0', () {
    expect(
      generateFixture('issue_42_openapi30.json'),
      throwsA(
        isA<OpenApiParseException>().having(
          (e) => e.toString(),
          'message',
          contains('missing required "items"'),
        ),
      ),
    );
  });
}

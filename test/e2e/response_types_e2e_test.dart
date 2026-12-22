import 'package:test/test.dart';

import '../support/e2e.dart';

/// Runs the code generated from `issue_36.json` against canned response bodies
/// (see `driver/response_types_driver.dart`) and checks what each decodes to.
void main() {
  late Map<String, String> decoded;

  setUpAll(() async {
    final message = await runDriver('response_types_driver.dart', const [
      DriverFixture('issue_36.json', ''),
    ]);
    decoded = Map<String, String>.from(message as Map);
  });

  test('enums decode from their wire value, alone and in collections', () {
    expect(decoded['listEnums'], '[a, b]');
    expect(decoded['listColors'], '[red]');
    expect(decoded['readColor'], 'green');
    expect(decoded['readState'], 'b');
    expect(decoded['readRatio'], '1.0');
    expect(decoded['nestedEnums'], '[{k: [a]}]');
    expect(decoded['colorMap'], '{k: red}');
  });

  test('component arrays keep the item type of their typedef', () {
    expect(decoded['componentColors'], '[green]');
    expect(decoded['componentRows'], '[{n: x}]');
    expect(decoded['moreRows'], '[{n: y}]');
  });

  test('allOf-wrapped arrays get item models', () {
    expect(decoded['wrappedRows'], '[x]');
    expect(decoded['nestedWrappedRows'], '[[y]]');
  });

  test('recursive array refs inside maps stay raw lists', () {
    expect(decoded['readTree'], '[{a: [{b: []}]}]');
    expect(decoded['readTreeMap'], '{k: [{a: [{}]}]}');
    expect(decoded['readNullableTree'], '[{a: null}]');
  });

  test('a nullable intermediate allOf keeps the response nullable', () {
    expect(decoded['listNullableRows'], 'null');
  });

  test('a number enum matches its case without rounding', () {
    expect(decoded['readRatios'], '{a: 9007199254740993}');
    expect(decoded['readOneRatio'], '9007199254740993');
    expect(decoded['listRatios'], '[9007199254740993]');
  });

  test('an alias inside a cycle keeps the nullability of its target', () {
    expect(decoded['readLoop'], '[{k: null}]');
    expect(decoded['sendLoop'], 'ok');
    expect(decoded['readOptionalTree'], '[{a: null}]');
  });

  test('statuses other than 200 decode', () {
    expect(decoded['listItems'], '[x]');
    expect(decoded['getJob'], '1');
  });

  test('binary strings, unions without a class and allOf primitives', () {
    expect(decoded['readBlobs'], '{k: xx}');
    expect(decoded['readLoose'], '{a: 1, b: c}');
    expect(decoded['listNames'], '[n]');
  });

  test(
    'a one-member allOf around an inline enum decodes to its wire value',
    () {
      expect(decoded['readWrapped'], 'a');
      expect(decoded['listWrapped'], '[b]');
      expect(decoded['listValues'], '[a]');
      expect(decoded['readAlias'], 'red');
      expect(decoded['listAlias'], '[green]');
      expect(decoded['listAliases'], '[red]');
      expect(decoded['readCounts'], '{a: {b: 1}}');
      expect(decoded['readAmounts'], '{a: 9007199254740993}');
    },
  );
}

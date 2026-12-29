import 'package:test/test.dart';

import '../support/fixtures.dart';

void main() {
  late Map<String, String> files;

  setUpAll(() async {
    final generated = await generateFixture('content_parameters_scalars.yaml');
    files = generated.files;
  });

  String service() =>
      files.entries.firstWhere((e) => e.key.startsWith('services/')).value;

  group('ServiceGenerator — content parameters of strong scalars', () {
    test('nested arrays are converted down to their items', () {
      final rich = requestSource(service(), 'rich');
      expect(
        rich.replaceAll(RegExp(r'\s+'), ''),
        contains('matrix.map((e)=>e.map((e1)=>e1.toIso8601String()).toList())'),
      );
    });

    test('a Decimal number is written as a JSON number', () {
      final rich = requestSource(service(), 'rich');
      expect(rich, contains("'amount': amount.toString()"));
      expect(rich, contains("'[' + amounts.map((e1) => e1.toString())"));
      expect(rich, isNot(contains('jsonEncode(amount')));
    });

    test('a typed header imports its strong type', () {
      expect(service(), contains('UuidValue xRequest'));
      expect(service(), contains("import 'package:uuid/uuid_value.dart';"));
    });
  });
}

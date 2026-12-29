import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// Compiles and runs the code generated from `duplicate_operation_ids.yaml`
/// (see `driver/duplicate_operation_ids_driver.dart`): operations that share
/// an operationId must each keep a method and models of their own.
void main() {
  late Map<String, String> files;
  late List<String> warnings;

  setUpAll(() async {
    final generated = await generateFixture('duplicate_operation_ids.yaml');
    files = generated.files;
    warnings = generated.warnings;
  });

  test('every operation keeps its own method and models', () async {
    final message = await runGeneratedDriver(
      files,
      'duplicate_operation_ids_driver.dart',
    );
    final results = Map<String, Object?>.from(message as Map);
    expect(results['methods'], hasLength(3));
    expect(results['a'], 'one');
    expect(results['b'], 2);
    expect(results['c'], true);
    expect(results['request'], 'b');
  });

  test('the duplicates are reported once, naming each operation', () {
    final duplicates =
        warnings.where((w) => w.contains('Duplicate operationId')).toList();
    expect(duplicates, hasLength(1));
    expect(
      duplicates.single,
      allOf(
        contains('getThing'),
        contains('GET /a'),
        contains('GET /b'),
        contains('GET /c'),
        contains('POST /c'),
        isNot(contains('listThings')),
      ),
    );
  });

  test('the first operation keeps the plain name, the others a suffix', () {
    final a = files['services/a_api.dart']!;
    expect(requestSource(a, 'getThing'), contains("'/a'"));
    expect(requestSource(a, 'getThing3'), contains("'/c'"));
    expect(files['services/b_api.dart'], contains('getThing'));
  });
}

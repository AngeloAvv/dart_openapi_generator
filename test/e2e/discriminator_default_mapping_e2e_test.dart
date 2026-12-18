import 'package:dart_openapi_generator/src/unknown_discriminator.dart';
import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// Runs the code generated from `discriminator_default_mapping.yaml`, in
/// lenient mode, against a canned Dio adapter (see
/// `driver/default_mapping_driver.dart`): a missing or unmapped discriminator
/// value decodes into the `defaultMapping` schema, on a `oneOf` and on an
/// `allOf` base, and no `Unknown` variant is generated.
void main() {
  late Map<String, Object?> found;
  late Map<String, String> files;

  setUpAll(() async {
    final generated = await generateFixture(
      'discriminator_default_mapping.yaml',
      unknownDiscriminator: UnknownDiscriminator.lenient,
    );
    files = generated.files;
    final message = await runGeneratedDriver(
      generated.files,
      'default_mapping_driver.dart',
    );
    found = Map<String, Object?>.from(message as Map);
  });

  test('a oneOf decodes an unmapped or missing value into the default', () {
    expect(found['shapes'], [
      'circle:2',
      'generic:hexagon:six',
      'generic:null:no kind',
      'generic:null:null kind',
      'square:4',
    ]);
  });

  test('an allOf base decodes an unmapped or missing value likewise', () {
    expect(found['animals'], [
      'dog:true',
      'cat:9',
      'other:ferret:mustelid',
      'other:null:unknown',
    ]);
    expect(found['defaultIsTypedAsOther'], isTrue);
  });

  test('defaultMapping wins over lenient: no Unknown variant is generated', () {
    expect(files.values.join(), isNot(contains('UnknownShape')));
    expect(files.values.join(), isNot(contains('UnknownAnimal')));
  });
}

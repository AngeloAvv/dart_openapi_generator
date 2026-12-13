import 'dart:io';
import 'dart:isolate';

import 'package:dart_openapi_generator/src/unknown_discriminator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixtures.dart';

/// Runs the code generated from `allof_base_discriminator.yaml` (see
/// `driver/allof_base_driver.dart`): a response typed as a base schema whose
/// subtypes extend it with `allOf` decodes into the subtype the discriminator
/// names.
void main() {
  late Map<String, Object?> found;

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('allof_base_e2e');
    addTearDown(() => dir.delete(recursive: true));

    final generated = await generateFixture('allof_base_discriminator.yaml');
    for (final MapEntry(:key, :value) in generated.files.entries) {
      File(p.join(dir.path, 'generated', key))
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
    }
    final driver = p.join(p.dirname(await fixturePath('')), 'e2e', 'driver');
    final main = File(
      p.join(driver, 'allof_base_driver.dart'),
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
    found = Map<String, Object?>.from(message as Map);
  });

  test('an explicit mapping decodes each subtype through the base', () {
    expect(found['cat'], 'cat:cat:true');
    expect(found['dog'], 'dog:dog:false');
  });

  test('a subtype that wraps only the base is a variant of it', () {
    expect(found['bird'], 'bird:bird');
  });

  test('the base mapped to itself is not decoded through itself', () {
    expect(found['base'], 'ArgumentError');
  });

  test('without a mapping the schema name is the discriminator value', () {
    expect(found['car'], 'car:Car:4');
    expect(found['bike'], 'bike:Bike:21');
  });

  test('a subtype keeps the inherited property when encoded', () {
    expect(found['catJson'], {'kind': 'cat', 'meows': true});
  });

  test('a subtype stays usable on its own', () {
    expect(found['subtypeAlone'], isTrue);
  });

  test('an unknown or missing discriminator value is rejected', () {
    expect(found['unknown'], 'ArgumentError');
    expect(found['missing'], 'ArgumentError');
  });

  test(
    'a form body typed as the base is sent as it is, with a warning',
    () async {
      final generated = await generateFixture('allof_base_discriminator.yaml');
      final animals = generated.files['services/animals_api.dart']!;
      for (final method in ['createAnimalForm', 'uploadAnimal']) {
        expect(methodSource(animals, method), contains('Object body'));
      }
      expect(
        generated.warnings.where((w) => w.contains('not a single object')),
        hasLength(2),
      );
    },
  );

  test('a form body typed as a subtype keeps its typed encoding', () async {
    final generated = await generateFixture('allof_base_discriminator.yaml');
    final animals = generated.files['services/animals_api.dart']!;
    final method = methodSource(animals, 'createBirdForm');
    expect(method, contains('Bird body'));
    expect(method, isNot(contains('Object body')));
  });

  test('an inline allOf over the base keeps the inherited members', () async {
    final generated = await generateFixture('allof_base_discriminator.yaml');
    for (final name in ['tag_animal_request', 'tag_animal_response']) {
      final model = generated.files['models/$name.dart'];
      expect(model, isNotNull, reason: name);
      expect(model, contains('kind'), reason: name);
    }
    expect(
      generated.files['models/tag_animal_request.dart'],
      contains('extra'),
    );
  });

  test('lenient mode and lenient_unions apply to the base', () async {
    final lenient = await generateFixture(
      'allof_base_discriminator.yaml',
      unknownDiscriminator: UnknownDiscriminator.lenient,
    );
    final listed = await generateFixture(
      'allof_base_discriminator.yaml',
      lenientUnions: ['Animal'],
    );
    final all = lenient.files.values.join('\n');
    expect(all, contains('class UnknownAnimal'));
    expect(all, contains('class UnknownVehicle'));
    final some = listed.files.values.join('\n');
    expect(some, contains('class UnknownAnimal'));
    expect(some, isNot(contains('class UnknownVehicle')));
  });
}

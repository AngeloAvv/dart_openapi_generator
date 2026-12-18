import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// Compiles and runs the code generated from `colliding_names.yaml` (see
/// `driver/colliding_names_driver.dart`): names that collide once converted
/// to Dart identifiers must each keep a class, a file, a field, a method and a
/// parameter of their own. A text assertion cannot tell whether the result
/// compiles.
void main() {
  late Map<String, Object?> results;
  late Map<String, String> files;

  setUpAll(() async {
    final generated = await generateFixture('colliding_names.yaml');
    files = generated.files;
    final message = await runGeneratedDriver(
      files,
      'colliding_names_driver.dart',
    );
    results = Map<String, Object?>.from(message as Map);
  });

  test('tags that convert alike get a service, a file and a field each', () {
    expect(results['services'], [
      'FooApi',
      'Foo2Api',
      'PetStoreApi',
      'PetStore2Api',
    ]);
    expect(
      files.keys,
      containsAll([
        'services/_foo_api.dart',
        'services/foo2_api.dart',
        'services/pet_store_api.dart',
        'services/pet_store2_api.dart',
      ]),
    );
    expect(files['services/pet_store_api.dart'], contains('listDotted'));
    expect(files['services/pet_store2_api.dart'], contains('listSlashed'));
  });

  test('operation ids that convert alike keep both methods', () {
    expect(results['methods'], hasLength(3));
  });

  test('parameters that convert alike get a name each', () {
    final search = files['services/foo2_api.dart']!;
    expect(search, contains('cancelToken2'));
    expect(search, contains("queryParameters['a.b']"));
    expect(search, contains("queryParameters['a/b']"));
    expect(search, contains("specHeaders['a-b']"));
    expect(search, contains("queryParameters['cancel.token']"));
  });

  test('schemas whose class files would collide keep every model', () {
    expect(results['models'], ['x', 'y', 'z']);
    expect(
      files.keys,
      containsAll(['models/ab.dart', 'models/ab2.dart', 'models/ab3.dart']),
    );
  });

  test('a schema and a property joined by a slash do not collide', () {
    expect(results['A'], {'b/c': 'v'});
    expect(results['A/b'], 'w');
  });

  test('an enum cannot hide the core error constructors', () {
    expect(results['argument error'], 'one');
    expect(results['unknown value'], contains('Unknown ArgumentError2 value'));
  });

  test('enum values keep copyWith and escape \$ and \\', () {
    expect(results['copyWith'], 'copyWith');
    expect(results['dollar'], r'$dollar');
    expect(results['backslash'], r'back\slash');
    expect(results['quote'], "it's");
  });

  test('a discriminator property with a quote compiles and reports itself', () {
    expect(results['shape'], 'Circle');
    expect(results['missing'], contains("kind's"));
    expect(results['unknown'], contains("kind's"));
  });

  test('a client named like the Dio prefix compiles', () async {
    final generated = await generateFixture(
      'colliding_names.yaml',
      clientName: 'dio_',
    );
    final dioMessage = await runGeneratedDriver(
      generated.files,
      'dio_client_driver.dart',
    );
    final dioResults = Map<String, Object?>.from(dioMessage as Map);
    expect(dioResults['client'], 'dio_');
    expect(generated.files['api_client.dart'], contains('as dio__'));
  });

  test('a client named like a suffixed service keeps its name', () async {
    final generated = await generateFixture(
      'colliding_names.yaml',
      clientName: 'Foo2Api',
    );
    final namedMessage = await runGeneratedDriver(
      generated.files,
      'named_client_driver.dart',
    );
    final named = Map<String, Object?>.from(namedMessage as Map);
    expect(named['client'], 'Foo2Api');
    expect(named['services'], ['FooApi', 'Foo3Api']);
  });
}

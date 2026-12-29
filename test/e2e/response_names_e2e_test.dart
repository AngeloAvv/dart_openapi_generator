import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// Compiles the code generated from `response_names.yaml`: the model of a `201`
/// with a schema of its own must not take the name of an enum hoisted out of a
/// component, and only such a `201` takes a name.
void main() {
  late String source;
  late Object? message;

  setUpAll(() async {
    final generated = await generateFixture('response_names.yaml');
    source = generated.files.values.join('\n');
    message = await runGeneratedSource(generated.files, '''
import 'dart:isolate';
import 'generated/generated.dart';

void main(List<String> args, SendPort port) {
  final shape = GetShape.fromJson({'status201_response': 'a'});
  final created = GetShapeStatus201response.fromJson({'url': 'u'});
  port.send('\${shape.status201Response?.toJson()} \${created.url}');
}
''');
  });

  test('a hoisted enum and the model of a 201 both exist', () {
    expect(message, 'a u');
  });

  test('a 201 that differs only in the order of map keys shares the model', () {
    expect(source, contains('class SameOrderResponse '));
    expect(source, isNot(contains('class SameOrderStatus201response ')));
  });

  test('the order of a list tells two schemas apart', () {
    expect(source, contains('class RequiredOrderStatus201response '));
  });

  test('a 201 without a model of its own reserves no name', () {
    for (final component in ['RefCreated', 'NullableCreated', 'PlainCreated']) {
      expect(source, contains('enum ${component}Status201response {'));
    }
  });
}

import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// Names that only collide once the name converter has dropped separators:
/// each case must still generate one unambiguous, valid Dart identifier.
void main() {
  test(
    'a server enum of a client named like a number gets a valid name',
    () async {
      final generated = await generateFixture(
        'name_server_enum_client.yaml',
        clientName: r'$2',
      );
      final client = generated.files['api_client.dart']!;
      expect(client, isNot(contains('enum 2')));
      expect(
        client,
        contains(RegExp(r'enum [A-Za-z_$][A-Za-z0-9_$]*Server0Region ')),
      );
    },
  );

  test('a server enum never takes the name of a model', () async {
    final generated = await generateFixture('name_server_enum_schema.yaml');
    final client = generated.files['api_client.dart']!;
    expect(client, isNot(contains('enum ApiClientServer0ReGion ')));
    expect(client, contains('enum ApiClientServer0ReGion2 '));
    final model = generated.files.entries.firstWhere(
      (e) => e.value.contains('class ApiClientServer0ReGion '),
    );
    expect(model.key, isNot('api_client.dart'));
  });

  test(
    'colliding oneOf wrappers each find the fields of their branches',
    () async {
      final generated = await generateFixture('name_oneof_collision.yaml');
      expect(generated.files.keys, contains('models/choice.dart'));
    },
  );

  test('a service field never takes the name of the client class', () async {
    final generated = await generateFixture(
      'name_client_field.yaml',
      clientName: 'foo',
    );
    final client = generated.files['api_client.dart']!;
    expect(client, contains('class foo '));
    expect(client, contains('FooApi foo2'));
    expect(client, isNot(contains('FooApi foo;')));
  });

  test('a client named Uri still strips the query API key', () async {
    final generated = await generateFixture(
      'parameter_serialization.yaml',
      clientName: 'Uri',
    );
    // The driver imports the client, so `Uri` is the client class there.
    final sent = await runGeneratedSource(generated.files, r"""
import 'dart:isolate';

import 'package:dio/dio.dart';

import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final dio = Dio(BaseOptions(baseUrl: 'https://api.test'));
  late String sent;
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        sent = options.uri.toString();
        handler.resolve(Response(requestOptions: options, statusCode: 204));
      },
    ),
  );
  final client = Uri(
    transport: DioTransport(dio),
    interceptors: [Uri.apiKeyQueryAuth('secret')],
  );
  await client.items.keyed(path: 'a', filter: KeyFilter(apiKey: 'x'));
  port.send(sent);
}
""");
    expect(sent, 'https://api.test/keyed?path=a&api_key=secret');
  });
}

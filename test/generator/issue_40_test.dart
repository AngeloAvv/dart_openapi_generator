import 'package:test/test.dart';

import '../support/fixtures.dart';

void main() {
  test('generates the schema and service for issue #40', () async {
    final generated = await generateFixture('issue_40.json');
    final sources = generated.files.values.join('\n');
    expect(sources, contains("final String? kind"));
    expect(sources, contains("final ExampleChoice? choice"));
    expect(sources, contains("const `example`"));
  });

  test('a union with no class to decode into is not typed as a map', () async {
    final generated = await generateFixture('issue_40_positions.json');
    final service =
        generated.files.entries
            .singleWhere((e) => e.key.startsWith('services/'))
            .value;
    final get = methodSource(service, 'getThing');
    expect(get, contains('Future<List<GetThingResponseItem>> getThing('));
    expect(get, contains('Object id, {'));
    expect(get, contains('List<Object>? ids,'));
    // An inline body keeps its own class.
    final put = methodSource(service, 'putThing');
    expect(put, contains('Future<PutThingResponse> putThing('));
    expect(put, contains('PutThingRequest? body,'));
  });
}

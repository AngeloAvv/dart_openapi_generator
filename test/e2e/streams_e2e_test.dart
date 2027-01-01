import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

/// Runs the code generated from `streams.yaml` against a local server (see
/// `driver/streams_driver.dart`).
void main() {
  late Map<String, Object?> result;

  setUpAll(() async {
    final message = await runDriver('streams_driver.dart', const [
      DriverFixture('streams.yaml', ''),
    ]);
    result = Map<String, Object?>.from(message as Map);
  });

  group('server-sent events', () {
    test('are read as the bytes arrive', () {
      expect(result['events'], [
        'added|1|1500|è',
        'message|1|null|b',
        'message||null|c',
      ]);
    });

    test('decode their data when it is read', () {
      expect(result['marker'], ['a']);
      expect(result['badData'], [
        'decoding FormatException',
        'decoding ArgumentError',
        'a',
      ]);
    });

    test('type the data after the item schema', () {
      expect(result['payloads'], ['a']);
      expect(result['texts'], [r'"one\ntwo"', '""']);
      expect(result['mixed'], ['message a', 'text {"text":"b"}']);
      expect(result['levels'], ['high']);
      expect(result['catOrNull'], ['null', 'cat true']);
    });
  });

  test('the name of an event picks the type of its data', () {
    expect(result['pets'], [
      'cat true',
      'dog false',
      'count 3',
      'born now',
      'decoding FormatException',
      'dog true',
    ]);
    expect(result['mappedPets'], ['cat true', 'dog true']);
    expect(result['unnamedPets'], ['dog true', 'cat false']);
    expect(result['directPets'], ['dog true', 'cat false']);
    expect(result['nullablePets'], ['null', 'gone now', 'cat true']);
    expect(result['petsOrNull'], ['null', 'null', 'dog true', 'cat true']);
  });

  test('JSON lines are decoded one by one', () {
    expect(result['lines'], ['1 a', 'decoding FormatException', '2 null']);
    expect(result['ndjson'], ['a', 'b']);
    expect(result['untyped'], ['1', '"a"', 'null', '[2]']);
    expect(result['jsonItems'], ['1', '2']);
    expect(result['wrapped'], ['1', '2']);
    expect(result['empty'], isEmpty);
  });

  test('JSON text sequences may span lines', () {
    expect(result['sequence'], [
      'a',
      'b',
      'decoding FormatException',
      'c',
      'd',
    ]);
  });

  test('a scalar of a JSON text sequence that may be cut is an error', () {
    expect(result['scalars'], [
      '1',
      'decoding FormatException',
      'decoding FormatException',
      '"a"',
      '[2]',
      '3',
      'decoding FormatException',
    ]);
  });

  test('models can be named like the classes the helpers use', () {
    expect(result['sdkNames'], ['1']);
  });

  test('text lines are delivered as they are', () {
    expect(result['log'], ['<a>', '<>', '<{b>']);
  });

  test('the request is sent when the stream is listened to', () {
    expect(result['requestsBeforeListen'], 0);
    expect(result['accepted'], [
      'text/event-stream t token=k&receiveTimeout=3',
      'x/y null ',
    ]);
  });

  test('items arrive while the response is open', () {
    expect(result['first'], 'live');
    expect(result['firstClosed'], 'closed');
    expect(result['firstOfSequence'], 'live');
  });

  test('cancelling the subscription closes the connection', () {
    expect(result['cancelled'], 'closed');
    expect(result['sharedToken'], isFalse);
    expect(result['pending'], 'closed');
  });

  test('cancelling the token ends the stream with an error', () {
    expect(result['token'], ['live', 'transport cancelled']);
    expect(result['tokenClosed'], 'closed');
    expect(result['cancelledBefore'], ['transport cancelled']);
    expect(result['cancelledError'], ['transport cancelled']);
  });

  test('a quiet stream only times out when asked to', () {
    expect(result['quiet'], ['a', 'b']);
    expect(result['clientTimeout'], ['a', 'transport timeout']);
  });

  test('a lost connection and a rejected status are ApiExceptions', () {
    expect(result['lost'], ['1', 'transport unknown']);
    expect(result['conflict'], 'busy {"reason":"busy"}');
    expect(result['down'], ['ApiResponseException 503']);
  });

  test('a response of several media types has a method for each stream', () {
    expect(result['bothJson'], 'json');
    expect(result['bothEvents'], ['a']);
    expect(result['bothLines'], ['1']);
    expect(result['bothErrors'], ['busy', 'busy']);
  });

  test('the twin gives the status and the headers', () {
    expect(result['twin'], '200 news [a]');
  });

  test('signatures and warnings', () async {
    final (:files, :warnings) = await generateFixture('streams.yaml');
    final api = files['services/stream_api.dart']!;
    for (final signature in [
      'Stream<ApiServerSentEvent<Message>> watchEvents(',
      'Stream<ApiServerSentEvent<Message>> watchPayloads(',
      'Stream<ApiServerSentEvent<String>> watchTexts(',
      'Stream<ApiServerSentEvent<Level>> watchLevels(',
      'Stream<ApiServerSentEvent<WatchPetsResponseItem>> watchPets(',
      'Stream<ApiServerSentEvent<String>> watchUnclear(',
      'Stream<ApiServerSentEvent<WatchDirectPetsResponseItem>> watchDirectPets(',
      'Stream<ApiServerSentEvent<WatchNullablePetsResponseItem?>> '
          'watchNullablePets(',
      'Stream<ApiServerSentEvent<Cat?>> watchCatOrNull(',
      'Stream<ApiServerSentEvent<String>> watchTextOrNull(',
      'Stream<int> exportWrapped(',
      'Future<Uint8List> readParts(',
      'Stream<ExportLinesResponseItem> exportLines(',
      'Stream<Message> exportNdjson(',
      'Stream<Object?> exportUntyped(',
      'Stream<Message> exportSequence(',
      'Stream<int> exportJsonItems(',
      'Stream<String> readLog(',
      'Future<Message> readBoth(',
      'Stream<ApiServerSentEvent<Message>> readBothEventStream(',
      'Stream<ReadBothJsonlResponseItem> readBothJsonl(',
      'Future<ApiResponse<Stream<Message>>> exportNdjsonWithResponse(',
    ]) {
      expect(api, contains(signature));
    }
    expect(warnings, [
      contains('"multipart/example+json-seq" are not streamed'),
      contains('"watchUnclear"'),
      contains('readParts (multipart/example+json-seq'),
    ]);

    // A stream does not share the model of an operation of its name.
    expect(api, contains('Future<List<ClashJsonlResponseItem>> clashJsonl('));
    expect(api, contains('Stream<ClashJsonl2responseItem> clashJsonl2('));
    expect(
      files['models/clash_jsonl_response_item.dart'],
      contains('final String? id;'),
    );
    // Nor do two streams of one name.
    expect(
      files['models/cross_foo_bar_response_item.dart'],
      contains('final int? id;'),
    );
    expect(
      files['models/cross_foo_bar2response_item.dart'],
      contains('final String? id;'),
    );
  });
}

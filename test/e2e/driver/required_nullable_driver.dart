// Driver of test/e2e/required_nullable_e2e_test.dart. Not analyzed in place:
// the test copies it next to the code generated from the fixture, then runs it
// in its own isolate.
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'generated/generated.dart';

/// Records the query and the body of each request, and answers 204.
class _RecordingAdapter implements HttpClientAdapter {
  final queries = <String>[];
  final requests = <RequestOptions>[];
  final bodies = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final body = BytesBuilder();
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        body.add(chunk);
      }
    }
    requests.add(options);
    queries.add(Uri.decodeQueryComponent(options.uri.query));
    bodies.add(utf8.decode(body.takeBytes()));
    return ResponseBody.fromString('', 204);
  }

  @override
  void close({bool force = false}) {}
}

Future<void> main(List<String> args, SendPort port) async {
  final adapter = _RecordingAdapter();
  final dio = Dio(BaseOptions(baseUrl: 'https://api.test'))
    ..httpClientAdapter = adapter;
  final api = ContactsApi(DioTransport(dio));

  final contact = Contact(
    phone: null,
    address: null,
    born: null,
    extra: null,
    secret: 's',
    pin: null,
  );
  const address = Address(city: 'Rome', zip: null);
  final card = Card(address: address, name: null);

  await api.createContact(contact);
  await api.sendForm(const FlatForm(name: 'Ada', phone: null));
  await api.sendNestedForm(
    body: NestedForm(card: card, phone: null, tags: ['a', 'b']),
  );
  await api.sendNestedForm();
  await api.sendMultipart(
    MultipartForm(address: address, name: 'Ada', phone: null),
  );
  final bodies = [...adapter.bodies];
  adapter.queries.clear();
  await api.findContacts(deep: card);
  await api.findContacts(flat: card);
  await api.findContacts(list: [address]);
  await api.findContacts(pick: card);
  await api.findContacts(
    merged: FindContactsMergedParameter(address: address, name: null, tag: 't'),
  );

  final queries = [...adapter.queries];

  adapter.requests.clear();
  await api.findReserved(card, xCard: card, cookie: card);
  final sent = adapter.requests.single;
  adapter.queries.clear();
  await api.findReserved(card, csv: card);
  await api.findReserved(card, deep: card);
  await api.findReserved(card, list: [address]);
  await api.findReserved(
    card,
    merged: FindReservedMergedParameter(address: address, name: null, tag: 't'),
  );
  await api.findReserved(card, pick: card);
  final reserved = [...adapter.queries];

  adapter.bodies.clear();
  await api.sendExtrasForm(
    ExtrasForm(name: 'Ada', additionalProperties: {'home': address}),
  );
  await api.sendComposedExtrasForm(
    ComposedExtrasForm(name: 'Ada', additionalProperties: {'home': address}),
  );

  final extras = [...adapter.bodies];

  adapter.queries.clear();
  await api.findMapUnion(deep: {'home': address});
  await api.findMapUnion(reserved: {'home': address});
  final mapUnions = [...adapter.queries];

  adapter.queries.clear();
  await api.findUntyped(any: address.toJson());
  await api.findUntyped(items: [address.toJson()]);
  await api.findUntyped(reserved: address.toJson());
  await api.findUntyped(any: 'a', reserved: 1);
  await api.findUntyped(union: address.toJson());
  await api.findUntyped(named: TextOrAny.fromJson(address.toJson()));
  await api.findUntyped(reservedUnion: address.toJson());
  adapter.requests.clear();
  await api.findUntyped(xUnion: address.toJson());
  final untypedHeader = adapter.requests.single.headers['X-Union'];
  final untyped = [...adapter.queries];

  adapter.bodies.clear();
  final cat = Cat(kind: 'cat', nick: null);
  await api.sendPetForm(PetForm(pet: cat));
  await api.sendWrappedPetForm(WrappedPetForm(pet: cat));

  final pets = [...adapter.bodies];

  adapter.bodies.clear();
  const map = {'k': null, 'l': 'v'};
  for (final form in [
    MapsForm(typed: map),
    MapsForm(untyped: map),
    MapsForm(open: map),
    MapsForm(free: map),
  ]) {
    await api.sendMapsForm(form);
  }
  await api.sendNullableExtrasForm(
    NullableExtrasForm(name: 'Ada', additionalProperties: map),
  );
  await api.sendPayloadForm(PayloadForm(payload: address.toJson()));
  await api.sendOnlyMapForm(OnlyMapForm(additionalProperties: map));

  port.send({
    'untyped': untyped,
    'untyped header': untypedHeader,
    'maps': [...adapter.bodies],
    'map unions': mapUnions,
    'pets': pets,
    'path': Uri.decodeComponent(sent.uri.path),
    'header': sent.headers['X-Card'],
    'cookie': Uri.decodeComponent(sent.headers['Cookie'] as String),
    'reserved': reserved,
    'extras': extras,
    'built': contact.toJson(),
    // A response has no writeOnly property.
    'decoded':
        Contact.fromJson({
          'phone': null,
          'address': null,
          'born': null,
          'extra': null,
          'id': null,
        }).toJson(),
    'set':
        Contact(
          phone: '1',
          address: address,
          born: DateTime.utc(2026),
          extra: 1,
          note: 'n',
          secret: 's',
          pin: '2',
        ).toJson(),
    'composed': Composed(nick: null).toJson(),
    'node': Node(next: null).toJson(),
    'nullable node': NullableNode(next: null).toJson(),
    'bodies': bodies,
    'queries': queries,
  });
}

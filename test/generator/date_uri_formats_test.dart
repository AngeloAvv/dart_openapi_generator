import 'package:dart_openapi_generator/src/date_time_converter.dart';
import 'package:dart_openapi_generator/src/date_type.dart';
import 'package:dart_openapi_generator/src/generator/model_generator.dart';
import 'package:dart_openapi_generator/src/generator/strong_scalars.dart';
import 'package:dart_openapi_generator/src/layout/model_layout.dart';
import 'package:dart_openapi_generator/src/layout/one_of_plan.dart';
import 'package:dart_openapi_generator/src/model/schema_object.dart';
import 'package:dart_openapi_generator/src/model/spec_document.dart';
import 'package:dart_openapi_generator/src/name_registry/name_registry.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';

const _date = PrimitiveSchema(primitiveType: 'string', format: 'date');
const _uri = PrimitiveSchema(primitiveType: 'string', format: 'uri');
const _uriReference = PrimitiveSchema(
  primitiveType: 'string',
  format: 'uri-reference',
);

SpecDocument _doc(Map<String, SchemaObject> schemas) => SpecDocument(
  specVersion: '3.1.0',
  title: 'Test',
  baseUrl: '',
  schemas: schemas,
  operations: const [],
  securitySchemes: const {},
);

String _source(
  Map<String, SchemaObject> schemas,
  String file, {
  DateType dateType = DateType.dateTime,
  DateTimeConverter converter = DateTimeConverter.iso8601,
}) {
  final doc = _doc(schemas);
  final plan = OneOfPlan.build(doc);
  final registry = buildNameRegistry(doc, oneOfPlan: plan);
  return ModelGenerator(
    registry,
    ModelLayout.build(doc, registry, oneOfPlan: plan),
    converter,
    strongScalars: StrongScalars(dateType: dateType),
  ).generate(doc)[file]!;
}

const _event = ObjectSchema(
  name: 'Event',
  properties: [
    SchemaProperty(specName: 'day', schema: _date, isRequired: true),
    SchemaProperty(specName: 'link', schema: _uri, isRequired: true),
    SchemaProperty(specName: 'alt', schema: _uriReference, isRequired: false),
    SchemaProperty(
      specName: 'days',
      schema: ArraySchema(items: _date),
      isRequired: false,
    ),
  ],
  required: ['day', 'link'],
);

void main() {
  group('format: date', () {
    test('is a DateTime at UTC midnight, written as yyyy-MM-dd', () {
      final src = _source({'Event': _event}, 'models/event.dart');
      expect(src, contains('final DateTime day;'));
      expect(
        src,
        contains("DateTime.parse((json['day'] as String) + 'T00:00:00Z')"),
      );
      expect(src, contains("'day': day.toIso8601String().substring(0, 10),"));
      expect(src, contains('final List<DateTime>? days;'));
      expect(
        src,
        contains('days!.map((e) => e.toIso8601String().substring(0, 10))'),
      );
    });

    test('is not affected by the date_time_converter', () {
      final src = _source(
        {'Event': _event},
        'models/event.dart',
        converter: DateTimeConverter.timestamp,
      );
      expect(src, contains("'day': day.toIso8601String().substring(0, 10),"));
      expect(src, isNot(contains('millisecondsSinceEpoch')));
    });

    test('with date_type: string stays a String', () {
      final src = _source(
        {'Event': _event},
        'models/event.dart',
        dateType: DateType.string,
      );
      expect(src, contains('final String day;'));
      expect(src, contains('final List<String>? days;'));
      expect(src, isNot(contains('DateTime')));
      // A uri is a Uri whatever the date_type.
      expect(src, contains('final Uri link;'));
    });

    test('in the values of additionalProperties', () {
      final src = _source({
        'Deadlines': const ObjectSchema(
          name: 'Deadlines',
          properties: [],
          required: [],
          additionalProperties: _date,
        ),
      }, 'models/deadlines.dart');
      expect(
        src,
        contains('final Map<String, DateTime> additionalProperties;'),
      );
      expect(src, contains("T00:00:00Z')"));
      expect(
        src.replaceAll(RegExp(r'\s+'), ' '),
        contains(
          'additionalProperties .map((k, v) => '
          'MapEntry(k, v.toIso8601String().substring(0, 10)))',
        ),
      );
    });
  });

  group('format: uri and uri-reference', () {
    test('are a Uri, parsed with Uri.parse and written with toString()', () {
      final src = _source({'Event': _event}, 'models/event.dart');
      expect(src, contains('final Uri link;'));
      expect(src, contains("Uri.parse(json['link'] as String)"));
      expect(src, contains("'link': link.toString(),"));
      expect(src, contains('final Uri? alt;'));
      expect(src, contains("Uri.parse(json['alt'] as String)"));
    });

    test('in array items and map values', () {
      final src = _source({
        'Links': const ObjectSchema(
          name: 'Links',
          properties: [
            SchemaProperty(
              specName: 'mirrors',
              schema: ArraySchema(items: _uri),
              isRequired: true,
            ),
          ],
          required: ['mirrors'],
          additionalProperties: _uri,
        ),
      }, 'models/links.dart');
      expect(src, contains('final List<Uri> mirrors;'));
      expect(src, contains('Uri.parse(e as String)'));
      expect(src, contains('final Map<String, Uri> additionalProperties;'));
      expect(src, contains('MapEntry(k, v.toString())'));
      expect(src, contains('mirrors.map((e) => e.toString()).toList()'));
    });
  });

  group('parameters and oneOf branches (whole pipeline)', () {
    late Map<String, String> files;

    setUpAll(() async {
      files = (await generateFixture('date_uri_formats.yaml')).files;
    });

    test('path and query parameters are typed and sent as text', () {
      final api = files['services/events_api.dart']!;
      expect(api, contains('DateTime day'));
      expect(api, contains('DateTime? since'));
      expect(api, contains('Uri? callback'));
      expect(
        api,
        contains(
          r'${Uri.encodeComponent(day.toIso8601String().substring(0, 10))}',
        ),
      );
      expect(api, contains('since?.toIso8601String().substring(0, 10)'));
      expect(api, contains('callback?.toString()'));
    });

    test('a date branch of a oneOf is wrapped as <Union>Date', () {
      expect(files['models/moment.dart'], contains('MomentDate'));
    });

    test('date_type: string keeps dates as Strings in the services', () async {
      final api =
          (await generateFixture(
            'date_uri_formats.yaml',
            dateType: DateType.string,
          )).files['services/events_api.dart']!;
      expect(api, contains('String day'));
      expect(api, contains('String? since'));
      expect(api, contains('Uri? callback'));
    });
  });
}

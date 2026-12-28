import 'package:dart_openapi_generator/src/generator/service_generator.dart';
import 'package:dart_openapi_generator/src/layout/model_layout.dart';
import 'package:dart_openapi_generator/src/model/schema_object.dart';
import 'package:dart_openapi_generator/src/model/spec_document.dart';
import 'package:dart_openapi_generator/src/name_registry/name_registry.dart';
import 'package:test/test.dart';

// Converting a nested schema twice per level takes 2^depth: at this depth a
// billion conversions, against a few dozen when it is converted once.
const _depth = 30;

const _dateTime = PrimitiveSchema(primitiveType: 'string', format: 'date-time');
const _decimal = PrimitiveSchema(primitiveType: 'number', format: 'decimal');
const _string = PrimitiveSchema(primitiveType: 'string');

ObjectSchema _object(
  Map<String, SchemaObject> properties, [
  SchemaObject? additional,
]) => ObjectSchema(
  properties: [
    for (final MapEntry(:key, :value) in properties.entries)
      SchemaProperty(specName: key, schema: value, isRequired: false),
  ],
  required: const [],
  additionalProperties: additional,
);

SchemaObject _nest(
  SchemaObject leaf,
  SchemaObject Function(SchemaObject) wrap, [
  int depth = _depth,
]) {
  var schema = leaf;
  for (var i = 0; i < depth; i++) {
    schema = wrap(schema);
  }
  return schema;
}

/// The service of one operation, taking [schema] as a query parameter or, when
/// [body] is set, as its JSON body.
String _service(
  SchemaObject schema, {
  bool body = false,
  String? contentMediaType,
}) {
  final doc = SpecDocument(
    specVersion: '3.0.3',
    title: 'Test',
    baseUrl: 'https://api.example.com',
    schemas: const {},
    securitySchemes: const {},
    operations: [
      OperationItem(
        path: '/things',
        method: 'post',
        operationId: 'sendThing',
        tags: const ['things'],
        parameters: [
          if (!body)
            ParameterObject(
              name: 'q',
              location: 'query',
              required: true,
              schema: schema,
              contentMediaType: contentMediaType,
            ),
        ],
        requestBody:
            body
                ? RequestBodyObject(
                  required: true,
                  mediaType: 'application/json',
                  schema: schema,
                )
                : null,
        responses: const {
          '204': ResponseObject(statusCode: '204', mediaType: null),
        },
        security: const [],
      ),
    ],
  );
  final registry = buildNameRegistry(doc);
  return ServiceGenerator(
    registry,
    ModelLayout.build(doc, registry),
  ).generate(doc)['services/things_api.dart']!;
}

int _count(String text, String source) => text.allMatches(source).length;

void main() {
  for (final (name, wrap) in <(String, SchemaObject Function(SchemaObject))>[
    ('one property', (s) => _object({'x': s})),
    ('two properties', (s) => _object({'x': s, 'y': _string})),
  ]) {
    test('an inline object nested deep with $name per level is converted '
        'once per level', () {
      final source = _service(_nest(_dateTime, wrap));
      expect(_count('.toIso8601String()', source), 1);
      expect(source.length, lessThan(100000));
    });
  }

  test('list bodies of arrays nested deep are converted once per level', () {
    final source = _service(
      _nest(_dateTime, (s) => ArraySchema(items: s)),
      body: true,
    );
    expect(_count('.toIso8601String()', source), 1);
    expect(source.length, lessThan(20000));
  });

  // JSON text repeats the plain conversion of each subtree as its fallback:
  // quadratic, not exponential.
  test('a deep JSON parameter with a number Decimal stays bounded', () {
    const depth = 10;
    final source = _service(
      _nest(_decimal, (s) => _object({'x': s, 'y': _string}), depth),
      contentMediaType: 'application/json',
    );
    expect(_count('is Decimal ?', source), lessThanOrEqualTo(2 * depth));
    expect(source.length, lessThan(100000));
  });

  test('a union of inline maps converts their nested schemas once', () {
    final source = _service(
      _nest(
        _dateTime,
        (s) => OneOfSchema(
          variants: [
            _string,
            _object({'x': _string}),
            _object(const {}, s),
          ],
        ),
        25,
      ),
    );
    expect(_count('.toIso8601String()', source), 1);
    expect(source.length, lessThan(20000));
  });
}

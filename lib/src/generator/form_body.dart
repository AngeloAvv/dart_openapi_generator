import '../date_time_converter.dart';
import '../layout/model_layout.dart';
import '../model/all_of_flattening.dart';
import '../model/media_type.dart';
import '../model/schema_object.dart';
import '../model/spec_document.dart';
import '../name_registry/name_registry.dart';
import 'strong_scalars.dart';
import 'code_builder_helpers.dart';
import 'const_default.dart';
import 'dio_prefix.dart';

/// One property of a form body model (`application/x-www-form-urlencoded` or
/// `multipart/form-data`), as the service method encodes it.
final class FormProperty {
  /// The property name in the spec, i.e. the field name on the wire.
  final String wireName;

  /// The Dart field holding it on the body model.
  final String fieldName;

  final SchemaObject schema;

  /// Whether the Dart field is nullable: an optional property, or a
  /// `nullable` one. A null value is never sent.
  final bool isNullable;

  /// Whether `toJson()` writes a null of this property, which a form cannot
  /// carry.
  final bool writesNull;

  /// The Encoding Object declared for this property, if any.
  final EncodingObject? encoding;

  const FormProperty({
    required this.wireName,
    required this.fieldName,
    required this.schema,
    required this.isNullable,
    this.encoding,
    this.writesNull = false,
  });
}

/// The properties of the form body model [modelSpecName], whose schema is
/// [schema], in spec order; null when the schema is not an object the
/// generator can encode field by field.
///
/// An `allOf` is merged the way [ModelGenerator] merges it — the `object`
/// members only, first occurrence of a property wins, `required` lists
/// unioned — so every property listed here is a field of the generated class.
/// A `readOnly` property is left out: it is never sent.
List<FormProperty>? formProperties(
  SchemaObject schema,
  String modelSpecName,
  NameRegistry registry,
  Map<String, EncodingObject> encoding,
  ConstDefaults defaults,
  ModelLayout layout,
) {
  final List<SchemaProperty> properties;
  final Set<String> required;
  switch (schema) {
    case ObjectSchema():
      properties = schema.properties;
      required = schema.required.toSet();
    case AllOfSchema():
      final flat = flattenAllOf(schema);
      required = flat.required;
      properties = flat.properties.values.toList();
    default:
      return null;
  }
  return [
    // A readOnly property is never sent, as `toJson()` leaves it out.
    for (final prop in properties)
      if (!prop.isReadOnly)
        _formProperty(
          prop,
          isRequired: prop.isRequired || required.contains(prop.specName),
          fieldName: registry.dartFieldName(modelSpecName, prop.specName),
          encoding: encoding[prop.specName],
          defaults: defaults,
          layout: layout,
        ),
  ];
}

FormProperty _formProperty(
  SchemaProperty prop, {
  required bool isRequired,
  required String fieldName,
  required EncodingObject? encoding,
  required ConstDefaults defaults,
  required ModelLayout layout,
}) {
  // The nullability of the field, as [ModelGenerator] declares it.
  final hasDefault = defaults.ofProperty(prop, isRequired: isRequired) != null;
  final isNullable =
      hasDefault
          ? defaults.isNullable(prop.schema)
          : !isRequired || prop.schema.isNullable || prop.isWriteOnly;
  return FormProperty(
    wireName: prop.specName,
    fieldName: fieldName,
    schema: prop.schema,
    isNullable: isNullable,
    writesNull:
        hasDefault && isNullable ||
        layout.writesNull(prop, isRequired: isRequired),
    encoding: encoding,
  );
}

/// Encodes form bodies into Dart statements of a generated service method.
///
/// Both encoders read the body model through its fields and never send a
/// null value: an optional property left unset, and a `nullable` one set to
/// null, are omitted from the body, even where `toJson()` writes the null.
final class FormBodyEncoder {
  final DateTimeConverter _dateTimeConverter;
  final StrongScalars _scalars;

  /// Receives one message per spec construct that cannot be encoded as the
  /// spec describes it; the message is completed by the caller with the
  /// operation it belongs to.
  final void Function(String) _warn;

  FormBodyEncoder(this._dateTimeConverter, this._warn, [StrongScalars? scalars])
    : _scalars = scalars ?? StrongScalars();

  // ---------------------------------------------------------------------------
  // application/x-www-form-urlencoded
  // ---------------------------------------------------------------------------

  /// The `ListFormat` of each array property whose serialization differs from
  /// Dio's default (`ListFormat.multi`, i.e. `tags=a&tags=b` — the OpenAPI
  /// default `style: form`, `explode: true`), keyed by wire name.
  ///
  /// The body itself is sent as `body.toJson()`, which Dio encodes:
  /// scalars as text (`true`/`false` for booleans), date-times and enums
  /// through their `toJson()` wire value, nested objects in bracket notation
  /// (`meta%5Bkey%5D=value`, the `deepObject` style). Every construct whose
  /// declared serialization this cannot honour is reported to the warning
  /// sink.
  Map<String, String> urlEncodedListFormats(List<FormProperty> properties) {
    final formats = <String, String>{};
    for (final p in properties) {
      final encoding = p.encoding;
      final schema = _effective(p.schema);
      final style = encoding?.style ?? 'form';
      final explode = encoding?.explode ?? style == 'form';

      if (encoding?.allowReserved ?? false) {
        _warn(
          'form property "${p.wireName}" declares "allowReserved: true", which '
          'is not supported: reserved characters are percent-encoded.',
        );
      }
      if (encoding?.contentType != null) {
        _warn(
          'form property "${p.wireName}" declares the content type '
          '"${encoding!.contentType}", which is ignored for '
          'application/x-www-form-urlencoded: the value is sent as text.',
        );
      }

      final shapes = unionShapes(schema);
      if (schema is OneOfSchema ? shapes.map : _isObjectLike(schema)) {
        if (style != 'deepObject') {
          _warn(
            'form property "${p.wireName}" is an object; it is sent in bracket '
            'notation ("${p.wireName}[key]=value", the deepObject style), not '
            'in the "$style" style the spec declares.',
          );
        }
      }
      // Which of its branches a union holds is only known at run time: its
      // list is formatted when it is one.
      if (schema is ArraySchema || schema is OneOfSchema && shapes.list) {
        if (schema is ArraySchema &&
            _isObjectLike(_effective(schema.items)) &&
            !isClasslessValueUnion(_effective(schema.items))) {
          _warn(
            'form property "${p.wireName}" is an array of objects, which '
            'OpenAPI does not define for forms; it is sent in bracket '
            'notation ("${p.wireName}[0][key]=value").',
          );
        } else if (!explode) {
          final format = switch (style) {
            'form' => '${dioRef('ListFormat')}.csv',
            'spaceDelimited' => '${dioRef('ListFormat')}.ssv',
            'pipeDelimited' => '${dioRef('ListFormat')}.pipes',
            _ => null,
          };
          if (format == null) {
            _warn(
              'form property "${p.wireName}" declares the unsupported style '
              '"$style"; it is sent as repeated fields '
              '("${p.wireName}=a&${p.wireName}=b").',
            );
          } else {
            formats[p.wireName] = format;
          }
        }
      }
    }
    return formats;
  }

  // ---------------------------------------------------------------------------
  // multipart/form-data
  // ---------------------------------------------------------------------------

  /// The statements adding every property of `body` to a `FormData` named
  /// `formData`.
  ///
  /// One part per property, in spec order; an array is sent as one part per
  /// item, all under the property name. Following the Encoding Object
  /// defaults: a scalar is a text field, a binary property is a file part (a
  /// `clone()` of the caller's `MultipartFile`, which is therefore never used
  /// up), an object is an `application/json` part. A declared
  /// `encoding.contentType` turns a scalar into a part of that type.
  List<String> multipartStatements(List<FormProperty> properties) {
    final lines = <String>[];
    var hasBodyJson = false;
    for (final p in properties) {
      final encoding = p.encoding;
      if (encoding?.hasHeaders ?? false) {
        _warn(
          'multipart property "${p.wireName}" declares per-part headers, which '
          'are not generated.',
        );
      }
      final access = 'body.${p.fieldName}';
      final value = p.isNullable ? '$access!' : access;
      final schema = _effective(p.schema);
      // Nested lists and maps can hold Dart values that `jsonEncode`
      // cannot write: its wire form is taken from the codec of the body.
      String? wire;
      if (_needsBodyCodec(schema)) {
        if (!hasBodyJson) {
          lines.add('late final _bodyJson = body.toJson();');
          hasBodyJson = true;
        }
        wire = '_bodyJson[${dartStringLiteral(p.wireName)}]';
      }
      final List<String> adds;
      if (schema is ArraySchema && !isBinarySchema(schema)) {
        final itemAdd = _partAdd(
          p,
          _effective(schema.items),
          'item',
          isItem: true,
        );
        final source = wire == null ? value : '($wire as List<dynamic>)';
        final items =
            isNullableThroughAliases(schema.items)
                ? '$source.nonNulls'
                : source;
        adds = ['for (final item in $items) {', itemAdd, '}'];
      } else if (schema is ArraySchema) {
        adds = [
          'for (final item in $value) {',
          'formData.files.add(MapEntry(${dartStringLiteral(p.wireName)}, item.clone()));',
          '}',
        ];
      } else {
        adds = [_partAdd(p, schema, wire ?? value)];
      }
      if (p.isNullable) {
        lines
          ..add('if ($access != null) {')
          ..addAll(adds)
          ..add('}');
      } else {
        lines.addAll(adds);
      }
    }
    return lines;
  }

  /// Whether a JSON part needs the recursive conversions of the model.
  bool _needsBodyCodec(SchemaObject schema) => switch (_effective(schema)) {
    ArraySchema(:final items) =>
      _effective(items) is ArraySchema
          ? !isBinarySchema(_effective(items))
          : _needsBodyCodec(items),
    ObjectSchema(name: null, properties: [], :final additionalProperties) =>
      additionalProperties is SchemaObject,
    _ => false,
  };

  /// The statement adding the part [value] (one property, or one item of an
  /// array property) of [property], whose schema is [schema].
  String _partAdd(
    FormProperty property,
    SchemaObject schema,
    String value, {
    bool isItem = false,
  }) {
    final name = dartStringLiteral(property.wireName);

    if (isBinarySchema(schema)) {
      return 'formData.files.add(MapEntry($name, $value.clone()));';
    }

    if (schema is OneOfSchema) {
      final shapes = unionShapes(schema);
      if (shapes.list || shapes.scalar) {
        return _unionAdds(
          property,
          _hasToJson(schema) ? '$value.toJson()' : value,
          isItem: isItem,
        );
      }
    }

    final contentType = _partContentType(property);
    final String? text = _textValue(schema, value);
    if (text != null) return _textPart(name, text, contentType);

    // An object (or anything else without a text form): a JSON part.
    if (schema is ArraySchema) {
      _warn(
        'multipart property "${property.wireName}" is an array of arrays; each '
        'inner array is sent as a JSON part.',
      );
    }
    final json = _hasToJson(schema) ? '$value.toJson()' : value;
    if (contentType != null &&
        classifyMediaType(contentType) != MediaTypeKind.json) {
      _warn(
        'multipart property "${property.wireName}" is an object declared as '
        '"$contentType"; only JSON is generated for object parts, so it is '
        'sent as application/json.',
      );
    }
    return _jsonPart(name, json, contentType);
  }

  /// The statement adding [json], the JSON value of a union: a scalar is sent
  /// as text, a list as one part per item and a map as a JSON part, like a
  /// property of the type it holds. A list that is itself an item ([isItem]) is
  /// a JSON part.
  String _unionAdds(
    FormProperty property,
    String json, {
    required bool isItem,
  }) {
    final name = dartStringLiteral(property.wireName);
    final contentType = _partContentType(property);
    final isScalar = 'is String || value is num || value is bool';
    final text = _textPart(name, 'value.toString()', contentType);
    final part = _jsonPart(name, 'value', contentType);
    final values =
        isItem
            ? '[$json]'
            : 'switch ($json) { final List<Object?> items => items, '
                'final item => [item] }';
    return 'for (final value in $values) { '
        'if (value $isScalar) { $text } else if (value != null) { $part } }';
  }

  /// The statement adding the text field [text], or a part of the declared
  /// [contentType].
  String _textPart(String name, String text, String? contentType) =>
      contentType == null
          ? 'formData.fields.add(MapEntry($name, $text));'
          : 'formData.files.add(MapEntry($name, '
              '${dioRef('MultipartFile')}.fromString($text, '
              'contentType: ${dioRef('DioMediaType')}.parse(${dartStringLiteral(contentType)}))));';

  /// The statement adding the JSON part [json], as [contentType] when that is
  /// a JSON type.
  String _jsonPart(String name, String json, String? contentType) {
    final partType =
        contentType != null &&
                classifyMediaType(contentType) == MediaTypeKind.json
            ? '${dioRef('DioMediaType')}.parse(${dartStringLiteral(contentType)})'
            : "${dioRef('DioMediaType')}('application', 'json')";
    return 'formData.files.add(MapEntry($name, '
        '${dioRef('MultipartFile')}.fromString(jsonEncode($json), contentType: $partType)));';
  }

  /// The media type of the part sent for [property], from its
  /// `encoding.contentType`; null for the default type of the part.
  ///
  /// The Encoding Object allows a comma-separated list and media type ranges,
  /// but a part is sent with a single, concrete type, which
  /// `DioMediaType.parse` must accept: the first concrete entry of a list is
  /// used, and a value without one falls back to the default. Both cases are
  /// warned about.
  String? _partContentType(FormProperty property) {
    final declared = property.encoding?.contentType;
    if (declared == null) return null;
    final entries = [
      for (final entry in declared.split(','))
        if (entry.trim().isNotEmpty) entry.trim(),
    ];
    final concrete =
        entries
            .where((entry) => _concreteMediaType.hasMatch(entry))
            .firstOrNull;
    if (concrete == null) {
      _warn(
        'multipart property "${property.wireName}" declares the content type '
        '"$declared", which has no concrete media type; the part is sent with '
        'its default type.',
      );
    } else if (entries.length > 1) {
      _warn(
        'multipart property "${property.wireName}" declares several content '
        'types ("$declared"); the part is sent as "$concrete".',
      );
    }
    return concrete;
  }

  /// The `String` sent for the scalar [value] of [schema], or null when the
  /// schema is not a scalar.
  String? _textValue(SchemaObject schema, String value) {
    if (isCyclicRef(schema)) return null;
    return switch (schema) {
      PrimitiveSchema(:final primitiveType, :final format)
          when _scalars.isStrong(primitiveType, format) =>
        _scalars.text(primitiveType, format, value),
      PrimitiveSchema(primitiveType: 'string', format: 'date-time') =>
        _dateTimeConverter == DateTimeConverter.timestamp
            ? '$value.millisecondsSinceEpoch.toString()'
            : '$value.toIso8601String()',
      PrimitiveSchema(primitiveType: 'string') => value,
      PrimitiveSchema() => '$value.toString()',
      EnumSchema(enumType: 'string') when schema.name != null =>
        '$value.toJson()',
      EnumSchema() when schema.name != null => '$value.toJson().toString()',
      // An inline enum is typed with its primitive.
      EnumSchema(enumType: 'string') => value,
      EnumSchema() => '$value.toString()',
      _ => null,
    };
  }

  /// Whether the Dart type of [schema] is a generated class with `toJson()`;
  /// otherwise the value is already JSON (a `Map` or a `List`).
  bool _hasToJson(SchemaObject schema) =>
      isCyclicRef(schema) ||
      (schema.name != null &&
          !isUntypedSchema(schema) &&
          (schema is ObjectSchema ||
              schema is AllOfSchema ||
              schema is OneOfSchema));
}

/// Whether the media type of an operation is one of the two form kinds.
bool isFormKind(MediaTypeKind? kind) =>
    kind == MediaTypeKind.formUrlEncoded || kind == MediaTypeKind.multipart;

/// A media type without wildcards, `type/subtype` optionally followed by
/// parameters (RFC 9110 tokens).
final _concreteMediaType = RegExp(
  r"^[!#$%&'+.^_`|~0-9A-Za-z-]+/[!#$%&'+.^_`|~0-9A-Za-z-]+\s*(;.*)?$",
);

bool _isObjectLike(SchemaObject schema) =>
    isCyclicRef(schema) ||
    schema is ObjectSchema ||
    schema is AllOfSchema ||
    schema is OneOfSchema;

/// Unwraps an anonymous single-member `allOf` (the OpenAPI 3.0 `nullable`
/// pattern, `allOf: [$ref]`) to the schema carrying the type.
SchemaObject _effective(SchemaObject schema) => switch (schema) {
  AllOfSchema() when schema.name == null && schema.schemas.length == 1 =>
    schema.schemas.first,
  _ => schema,
};

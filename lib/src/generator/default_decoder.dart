import 'dart:convert';

import '../date_time_converter.dart';
import '../layout/one_of_plan.dart';
import '../model/all_of_flattening.dart';
import '../model/schema_object.dart';
import '../name_registry/name_registry.dart';
import 'code_builder_helpers.dart';
import 'strong_scalars.dart';

/// What the generated `fromJson` puts in a property whose key is missing.
///
/// [source] is Dart source: the JSON the decoder of the property reads
/// ([isJson]), or the decoded value itself.
typedef PropertyDefault = ({String source, bool isJson});

/// Decides which `default`s the generated `fromJson` can apply.
///
/// A default is written in the generated code as JSON and read by the decoder
/// of its property, so it is applied only when that decoder is known to accept
/// it and to end. Rather than inferring that from the shape of the schema,
/// this class runs the generated decoder on the value, step by step: same
/// casts, same order of properties and of union variants, same nested
/// defaults. It has to follow the decoding expressions of `ModelGenerator`.
///
/// Decoding a default never depends on the payload, so each one is decided
/// once per document and an object nested in it only asks for the decision.
///
/// The value is read twice. The first reading takes it as authored: it tells
/// whether the value fits, and with [DateTimeConverter.timestamp] it finds the
/// date-times, which the spec spells in ISO 8601, and turns them into
/// timestamps. The second one takes the resulting JSON, as the generated code
/// does, and applies the nested defaults. The two must agree on every variant
/// and every date-time.
final class DefaultDecoder {
  final Map<String, SchemaObject> _schemas;
  final NameRegistry _registry;
  final OneOfPlan _plan;
  final StrongScalars _scalars;
  final bool _timestamps;

  /// Models whose binary properties are `ApiMultipartFile`s.
  final Set<String> _multipartBodies;

  /// Components emitted as a `List` typedef.
  final Set<String> _arrayComponents;

  /// Models decoded with the rules of an inline map value.
  final Set<String> _inlineMapValueModels;

  /// The value schema of an inline map, a `bool` or null.
  final Object? Function(ObjectSchema schema) _inlineMapValue;

  /// Whether a model has a map of extra keys, and the schema of its values.
  final ({bool kept, Object? values}) Function(
    String specName,
    ObjectSchema schema,
  )
  _extrasOf;

  /// How many objects a default may create, nested defaults included. Two
  /// defaults per object, each leading to the next schema, double at every
  /// step: a small acyclic document can ask for billions of them.
  static const maxObjects = 10000;

  DefaultDecoder({
    required Map<String, SchemaObject> schemas,
    required NameRegistry registry,
    required OneOfPlan plan,
    required StrongScalars scalars,
    required DateTimeConverter dateTimeConverter,
    required Set<String> multipartBodies,
    required Set<String> arrayComponents,
    required Set<String> inlineMapValueModels,
    required Object? Function(ObjectSchema schema) inlineMapValue,
    required ({bool kept, Object? values}) Function(
      String specName,
      ObjectSchema schema,
    )
    extrasOf,
  }) : _schemas = schemas,
       _registry = registry,
       _plan = plan,
       _scalars = scalars,
       _timestamps = dateTimeConverter == DateTimeConverter.timestamp,
       _multipartBodies = multipartBodies,
       _arrayComponents = arrayComponents,
       _inlineMapValueModels = inlineMapValueModels,
       _inlineMapValue = inlineMapValue,
       _extrasOf = extrasOf;

  /// The variants declared by the unions themselves, by spec name.
  late final Map<String, OneOfBranch> _variants = {
    for (final wrapper in _plan.wrapperSpecNames)
      for (final branch in _plan.branchesOf(wrapper))
        ...switch (branch) {
          InlineObjectBranch(:final specName) ||
          ValueBranch(:final specName) => {specName: branch},
          _ => const {},
        },
  };

  final Map<String, _Model> _models = {};
  final Map<String, List<String>> _orders = {};

  /// The decisions already made, with the objects each default creates.
  final Map<_PropertyKey, ({PropertyDefault? value, int objects})> _decided =
      {};

  /// The defaults being decided, outermost first.
  final List<_PropertyKey> _deciding = [];

  /// Readings of maps and lists, by the name of what reads them. Variants
  /// that share a shape, and one that fails, would otherwise read the same
  /// nested value again at every level.
  final Map<(String, Object, bool), ({_Reading? reading, int objects})> _read =
      {};

  /// What is being read: the same value read again by the same class is a
  /// union that leads back to itself.
  final Set<(String, Object?, bool)> _active = {};

  int _objects = 0;

  /// The default `fromJson` applies to [property] of the model [specName], or
  /// null when there is none it can apply.
  PropertyDefault? defaultOf(String specName, String property) {
    final model = _modelOf(specName);
    final prop =
        model?.properties.where((p) => p?.specName == property).firstOrNull;
    if (model == null || prop == null || !_hasDefault(prop)) return null;
    _objects = 0;
    return _decide(model, prop);
  }

  /// Whether `fromJson` looks at the default of [prop]: a required property
  /// must be there, and a `writeOnly` one never comes from the server.
  static bool _hasDefault(SchemaProperty prop) =>
      prop.constraints['default'] != null &&
      !prop.isRequired &&
      !prop.isWriteOnly;

  PropertyDefault? _decide(_Model model, SchemaProperty prop) {
    final key = (model.specName, prop.specName);
    if (_decided[key] case final decided?) {
      _countObjects(decided.objects);
      return decided.value;
    }
    // Applying this default leads to applying it again. Every default of the
    // loop is dropped, so that the outcome does not depend on which one was
    // asked for first; a default that only leads to the loop is not.
    if (_deciding.contains(key)) throw _DefaultLoop(key);

    final outer = _objects;
    _objects = 0;
    _deciding.add(key);
    PropertyDefault? value;
    try {
      value = _compute(model, prop);
    } on _DefaultLoop catch (loop) {
      if (loop.start != key) rethrow;
    } on _Unreadable {
      // Not applied.
    } finally {
      _deciding.removeLast();
      _decided[key] = (value: value, objects: value == null ? 0 : _objects);
      _objects = outer;
    }
    _countObjects(_decided[key]!.objects);
    return value;
  }

  PropertyDefault? _compute(_Model model, SchemaProperty prop) {
    final value = _toJson(prop.constraints['default']);
    final authored = _property(model, prop, value, authored: true);
    if (authored == null) return null;
    final json = authored.json;
    final reading = _property(model, prop, json, authored: false);
    if (reading?.trace == authored.trace) {
      return (source: _literal(json), isJson: true);
    }
    // An earlier variant takes the timestamp for a plain number: the variant
    // holding the date-time is built directly.
    final variant = authored.dateTimeVariant;
    if (variant == null || json is! _Timestamp) return null;
    return (
      source:
          '${_registry.dartClassName(variant)}'
          '(DateTime.parse(${dartStringLiteral(json.iso)}))',
      isJson: false,
    );
  }

  // ---------------------------------------------------------------------------
  // The generated decoder. Every method returns null where the generated code
  // throws.
  // ---------------------------------------------------------------------------

  /// `<Class>.fromJson(value)` for the class declared for [specName].
  _Reading? _fromJson(
    String specName,
    Object? value, {
    required bool authored,
  }) {
    final key = (specName, value, authored);
    final isCollection = value is Map || value is List;
    if (isCollection) {
      if (_read[(specName, value!, authored)] case final known?) {
        _countObjects(known.objects);
        return known.reading;
      }
    }
    if (!_active.add(key)) throw const _Unreadable();
    final before = _objects;
    try {
      final reading = _readClass(specName, value, authored: authored);
      if (isCollection) {
        _read[(specName, value!, authored)] = (
          reading: reading,
          objects: _objects - before,
        );
      }
      return reading;
    } finally {
      _active.remove(key);
    }
  }

  _Reading? _readClass(
    String specName,
    Object? value, {
    required bool authored,
  }) {
    if (_variants[specName] case ValueBranch(:final schema)) {
      // The class of an inline enum takes any string. A date-time it does not
      // list is meant for another variant, which its timestamp does reach.
      if (authored &&
          _timestamps &&
          schema is EnumSchema &&
          value is String &&
          !schema.values.contains(value) &&
          DateTime.tryParse(value) != null) {
        return null;
      }
      final reading = _decode(schema, value, authored: authored);
      return reading == null
          ? null
          : (
            json: reading.json,
            trace: reading.trace,
            dateTimeVariant: reading.trace == _dateTimeTrace ? specName : null,
          );
    }
    switch (_schemas[specName]) {
      case final OneOfSchema union:
        return _union(specName, union, value, authored: authored);
      case final EnumSchema schema:
        return _enum(schema, value, named: true);
      default:
    }
    final model = _modelOf(specName);
    return model == null || value is! Map<String, Object?>
        ? null
        : _object(model, value, authored: authored);
  }

  _Reading? _union(
    String specName,
    OneOfSchema union,
    Object? value, {
    required bool authored,
  }) {
    if (value is! Map && !_plan.isPolymorphic(specName)) return null;

    _Reading? variant(String name) {
      final reading = _fromJson(name, value, authored: authored);
      return reading == null
          ? null
          : (
            json: reading.json,
            trace: '$name(${reading.trace})',
            dateTimeVariant: reading.dateTimeVariant,
          );
    }

    final variants = _orders[specName] ??= _plan.decodeOrder(specName);
    final property = union.discriminatorPropertyName;
    if (property == null) {
      for (final name in variants) {
        // A variant that is not a value of its own is only tried on an object
        // here: a union that takes other values too gets them last.
        if (value is! Map && _variants[name] is! ValueBranch) continue;
        if (variant(name) case final reading?) return reading;
      }
      for (final name in variants) {
        if (value is Map || !_plan.isPolymorphic(name)) continue;
        if (variant(name) case final reading?) return reading;
      }
      return null;
    }

    if (value is! Map) return null;
    final tag = value[property]?.toString();
    final fallback = union.discriminatorDefaultMapping;
    if (tag == null && fallback == null) return null;
    final mapping = union.discriminatorMapping;
    // Like the generated `fromJson`: a `mapping` entry, else the component
    // name of a variant.
    final name =
        mapping?[tag]?.split('/').last ??
        variants
            .where(
              (v) =>
                  tag != null &&
                  _variants[v] is! InlineObjectBranch &&
                  _variants[v] is! ValueBranch &&
                  union.implicitNameOf(v) == tag,
            )
            .firstOrNull;
    if (name ?? fallback case final target?) return variant(target);
    return _plan.unknownVariantOf(specName) == null
        ? null
        : (json: value, trace: 'unknown', dateTimeVariant: null);
  }

  /// The arguments of the constructor call, in the order they are written.
  _Reading? _object(
    _Model model,
    Map<String, Object?> value, {
    required bool authored,
  }) {
    _countObjects(1);
    final json = {...value};
    final trace = StringBuffer('{');
    for (final prop in model.properties) {
      if (prop == null) {
        final values = model.extraValues;
        if (values is! SchemaObject) continue;
        for (final MapEntry(:key, value: extra) in value.entries) {
          if (model.declares(key)) continue;
          final reading = _item(
            values,
            extra,
            inlineMap: _inlineMapValueModels.contains(model.specName),
            authored: authored,
          );
          if (reading == null) return null;
          json[key] = reading.json;
          trace.write('$key:${reading.trace},');
        }
        continue;
      }
      final key = prop.specName;
      final isPresent = value.containsKey(key);
      if (!isPresent && _hasDefault(prop)) {
        if (!authored) _decide(model, prop);
        continue;
      }
      final member = value[key];
      if (member == null && !_acceptsMissing(prop, isPresent: isPresent)) {
        return null;
      }
      if (member == null && !unionAdmitsNull(prop.schema)) continue;
      if (!isPresent) continue;
      final reading = _property(model, prop, member, authored: authored);
      if (reading == null) return null;
      json[key] = reading.json;
      trace.write('$key:${reading.trace},');
    }
    trace.write('}');
    return (json: json, trace: '$trace', dateTimeVariant: null);
  }

  /// Whether `fromJson` accepts a null value of [prop], or its absence.
  bool _acceptsMissing(SchemaProperty prop, {required bool isPresent}) {
    if (isUntypedSchema(prop.schema)) {
      return isPresent || !prop.isRequired || prop.isWriteOnly;
    }
    if (!prop.isRequired || prop.schema.isNullable || prop.isWriteOnly) {
      return true;
    }
    if (prop.isReadOnly) return false;
    return isCyclicRef(prop.schema) && !_isCyclicArray(prop.schema) ||
        isPresent && unionAdmitsNull(prop.schema);
  }

  /// Reads the value of a property that is there.
  _Reading? _property(
    _Model model,
    SchemaProperty prop,
    Object? value, {
    required bool authored,
  }) {
    // No JSON is an ApiMultipartFile.
    if (_multipartBodies.contains(model.specName) &&
        isBinarySchema(prop.schema)) {
      return null;
    }
    return _decode(prop.schema, value, authored: authored);
  }

  /// Reads a list item or a map value.
  _Reading? _item(
    SchemaObject schema,
    Object? value, {
    required bool inlineMap,
    required bool authored,
  }) {
    if (value == null && schema.isNullable) return _asIs(null);
    if (inlineMap) {
      final target = aliasTarget(schema);
      if (target is ArraySchema) {
        return _list(target, value, inlineMap: true, authored: authored);
      }
      // These maps also take an integer written with a zero fraction.
      final isInteger =
          target is EnumSchema && target.enumType == 'integer' ||
          _primitiveOf(schema)?.primitiveType == 'integer';
      if (isInteger &&
          value is double &&
          value == value.truncateToDouble() &&
          // The range the generated decoder takes: `toInt` would clamp.
          value >= -9223372036854775808.0 &&
          value < 9223372036854775808.0) {
        final reading = _decode(target, value.toInt(), authored: authored);
        return reading == null ? null : _asIs(value);
      }
    }
    // An inline object that is not a map is cast to a map lazily, when it is
    // used: too late for a union to try its next variant.
    if (schema case ObjectSchema(
      name: null,
      :final properties,
      :final additionalProperties,
    ) when properties.isNotEmpty || additionalProperties is! SchemaObject) {
      if (value is! Map) throw const _Unreadable();
      return _raw(schema, value, authored: authored);
    }
    return _decode(schema, value, authored: authored);
  }

  _Reading? _decode(
    SchemaObject schema,
    Object? value, {
    required bool authored,
  }) {
    if (isUntypedSchema(schema)) return _asIs(value);
    final alias = aliasTarget(schema);
    if (_isCyclicArray(schema)) {
      return value is List ? _raw(schema, value, authored: authored) : null;
    }
    if (isCyclicRef(schema)) {
      return value is Map
          ? _fromJson(cyclicRefTargetName(schema), value, authored: authored)
          : null;
    }
    final name = schema.name;
    switch (schema) {
      case PrimitiveSchema():
        return _primitive(schema, value, authored: authored);
      case ArraySchema():
        return _list(schema, value, inlineMap: false, authored: authored);
      case EnumSchema():
        return _enum(schema, value, named: name != null);
      case ObjectSchema() when name == null:
        if (value is! Map<String, Object?>) return null;
        final values = _inlineMapValue(schema);
        if (schema.properties.isNotEmpty || values is! SchemaObject) {
          return _raw(schema, value, authored: authored);
        }
        final json = <String, Object?>{};
        final trace = StringBuffer('{');
        for (final MapEntry(:key, value: member) in value.entries) {
          final reading = _item(
            values,
            member,
            inlineMap: true,
            authored: authored,
          );
          if (reading == null) return null;
          json[key] = reading.json;
          trace.write('$key:${reading.trace},');
        }
        trace.write('}');
        return (json: json, trace: '$trace', dateTimeVariant: null);
      case AllOfSchema() when name != null:
        if (alias is ArraySchema || alias is EnumSchema) {
          return _decode(alias, value, authored: authored);
        }
        if (_primitiveOf(schema) case final primitive?) {
          return _primitive(primitive, value, authored: authored);
        }
        if (alias is OneOfSchema && alias.name != null) {
          return _fromJson(alias.name!, value, authored: authored);
        }
        return value is Map ? _fromJson(name, value, authored: authored) : null;
      case ObjectSchema() || OneOfSchema() when name != null:
        return _fromJson(name, value, authored: authored);
      default:
        // `as dynamic`: the value stays as it is.
        return _raw(schema, value, authored: authored);
    }
  }

  _Reading? _list(
    ArraySchema schema,
    Object? value, {
    required bool inlineMap,
    required bool authored,
  }) {
    if (value is! List) return null;
    final json = <Object?>[];
    final trace = StringBuffer('[');
    for (final item in value) {
      final reading = _item(
        schema.items,
        item,
        inlineMap: inlineMap,
        authored: authored,
      );
      if (reading == null) return null;
      json.add(reading.json);
      trace.write('${reading.trace},');
    }
    trace.write(']');
    return (json: json, trace: '$trace', dateTimeVariant: null);
  }

  _Reading? _enum(EnumSchema schema, Object? value, {required bool named}) {
    final json = value is _Timestamp ? value.milliseconds : value;
    final wires = schema.values.map((v) => v.toString());
    final isRead = switch (schema.enumType) {
      'integer' =>
        json is int && (!named || wires.any((w) => int.tryParse(w) == json)),
      'number' =>
        json is num &&
            (!named || wires.any((w) => double.tryParse(w) == json.toDouble())),
      'boolean' =>
        json is bool && (!named || wires.any((w) => (w == 'true') == json)),
      _ => json is String && (!named || wires.contains(json)),
    };
    return isRead ? _asIs(value) : null;
  }

  _Reading? _primitive(
    PrimitiveSchema schema,
    Object? value, {
    required bool authored,
  }) {
    final PrimitiveSchema(primitiveType: type, :format) = schema;
    final json = value is _Timestamp ? value.milliseconds : value;
    if (_isDateTime(schema)) {
      if (!_timestamps) {
        return json is String && DateTime.tryParse(json) != null
            ? _asIs(json)
            : null;
      }
      if (authored && json is String && DateTime.tryParse(json) != null) {
        return (
          json: _Timestamp(json),
          trace: _dateTimeTrace,
          dateTimeVariant: null,
        );
      }
      // The range of a DateTime.
      return json is int && json.abs() <= 8640000000000000
          ? (json: value, trace: _dateTimeTrace, dateTimeVariant: null)
          : null;
    }
    final bool isRead;
    if (_scalars.isStrong(type, format)) {
      isRead = switch (format) {
        'date' =>
          json is String && DateTime.tryParse('${json}T00:00:00Z') != null,
        'uri' ||
        'uri-reference' => json is String && Uri.tryParse(json) != null,
        'decimal' =>
          (type == 'number' || json is String) && _decimal.hasMatch('$json'),
        base64Format || base64UrlFormat => json is String && _isBase64(json),
        _ => json is String,
      };
    } else {
      isRead = switch (type) {
        'string' => json is String,
        'integer' => json is int,
        'number' || numericPrimitiveType => json is num,
        'boolean' => json is bool,
        _ => true,
      };
    }
    return isRead ? _asIs(value) : null;
  }

  // ---------------------------------------------------------------------------
  // Values the decoder keeps as they are
  // ---------------------------------------------------------------------------

  static _Reading _asIs(Object? value) => (
    json: value,
    trace: value is _Timestamp ? 'number' : '.',
    dateTimeVariant: null,
  );

  /// A [value] kept as the JSON received, whatever [schema] says of it. Its
  /// date-times still travel as timestamps.
  _Reading _raw(SchemaObject schema, Object? value, {required bool authored}) =>
      _asIs(authored ? _onTheWire(schema, value) : value);

  Object? _onTheWire(SchemaObject schema, Object? value) {
    var target = aliasTarget(schema);
    for (final seen = <String>{}; isCyclicRef(target);) {
      final name = cyclicRefTargetName(target);
      final next = _schemas[name];
      if (next == null || !seen.add(name)) return value;
      target = aliasTarget(next);
    }
    switch (target) {
      case OneOfSchema(:final variants):
        for (final variant in variants) {
          if (isCyclicRef(variant)) continue;
          final reading = _decode(variant, value, authored: true);
          if (reading != null) return reading.json;
        }
        return value;
      case ArraySchema(:final items) when value is List:
        return [for (final item in value) _onTheWire(items, item)];
      case ObjectSchema() || AllOfSchema() when value is Map<String, Object?>:
        final (properties, extras) = switch (target) {
          AllOfSchema() => () {
            final flat = flattenAllOf(target as AllOfSchema);
            return (flat.properties, flat.additionalProperties);
          }(),
          ObjectSchema(:final properties, :final additionalProperties) => (
            {for (final p in properties) p.specName: p},
            additionalProperties,
          ),
          _ => (const <String, SchemaProperty>{}, null),
        };
        return {
          for (final MapEntry(:key, value: member) in value.entries)
            key: switch (properties[key]?.schema ?? extras) {
              final SchemaObject schema => _onTheWire(schema, member),
              _ => member,
            },
        };
      case PrimitiveSchema() when _isDateTime(target):
        return _primitive(target, value, authored: true)?.json ?? value;
      default:
        return value;
    }
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  void _countObjects(int count) {
    _objects += count;
    if (_objects > maxObjects) throw const _Unreadable();
  }

  _Model? _modelOf(String specName) {
    if (_models[specName] case final known?) return known;
    final variant = _variants[specName];
    final declared =
        variant is InlineObjectBranch ? variant.schema : _schemas[specName];
    final ObjectSchema schema;
    switch (declared) {
      case ObjectSchema():
        schema = declared;
      case AllOfSchema() when !isUntypedSchema(declared):
        final flat = flattenAllOf(declared);
        schema = ObjectSchema(
          name: declared.name,
          properties: [
            for (final p in flat.properties.values)
              SchemaProperty(
                specName: p.specName,
                schema: p.schema,
                isRequired: flat.required.contains(p.specName),
                constraints: p.constraints,
                isReadOnly: p.isReadOnly,
                isWriteOnly: p.isWriteOnly,
              ),
          ],
          required: flat.required.toList(),
          additionalProperties: flat.additionalProperties,
        );
      default:
        return null;
    }
    final extras = _extrasOf(specName, schema);
    final fields = [
      for (final p in schema.properties)
        (name: _registry.dartFieldName(specName, p.specName), property: p),
    ];
    // The arguments are sorted by field name, the map of extra keys included.
    final sorted = <({String name, SchemaProperty? property})>[
      ...fields,
      if (extras.kept)
        (name: extraKeysField(fields.map((f) => f.name)), property: null),
    ]..sort((a, b) => a.name.compareTo(b.name));
    return _models[specName] = _Model(specName, [
      for (final field in sorted) field.property,
    ], extras.values);
  }

  bool _isCyclicArray(SchemaObject schema) {
    final target = aliasTarget(schema);
    return isCyclicRef(target) &&
        _arrayComponents.contains(cyclicRefTargetName(target));
  }

  static bool _isDateTime(PrimitiveSchema schema) =>
      schema.primitiveType == 'string' && schema.format == 'date-time';

  /// [schema] itself, or the primitive component it is an alias of: an alias
  /// of an inline primitive is a class.
  static PrimitiveSchema? _primitiveOf(SchemaObject schema) {
    final target = aliasTarget(schema);
    return target is PrimitiveSchema &&
            (identical(target, schema) || target.name != null)
        ? target
        : null;
  }

  /// Whether the generated decoder of bytes takes [text].
  static bool _isBase64(String text) {
    try {
      // Decoded too: `normalize` does not check the padding bits.
      base64Decode(base64.normalize(text.replaceAll(RegExp(r'\s'), '')));
      return true;
    } on FormatException {
      return false;
    }
  }

  /// What `Decimal.parse` accepts.
  static final _decimal = RegExp(
    r'^(?=[+-]?\.?\d)[+-]?\d*(\.\d*)?([eE][+-]?0*\d{1,4})?$',
  );

  /// [value] as JSON: YAML maps may have keys that are not strings. Every map
  /// and list is a new instance, which identifies it.
  static Object? _toJson(Object? value) => switch (value) {
    Map() => <String, Object?>{
      for (final e in value.entries) e.key.toString(): _toJson(e.value),
    },
    List() => <Object?>[for (final item in value) _toJson(item)],
    _ => value,
  };

  static String _literal(Object? json) => switch (json) {
    _Timestamp(:final iso) =>
      'DateTime.parse(${dartStringLiteral(iso)}).millisecondsSinceEpoch',
    String() => dartStringLiteral(json),
    List() => '<dynamic>[${json.map(_literal).join(', ')}]',
    Map() =>
      '<String, dynamic>{${json.entries.map((e) => '${dartStringLiteral(e.key as String)}: ${_literal(e.value)}').join(', ')}}',
    double() when json.isNaN => 'double.nan',
    double.infinity => 'double.infinity',
    double.negativeInfinity => 'double.negativeInfinity',
    _ => '$json',
  };
}

/// The name of the field with the keys a model does not declare. A real
/// property can resolve to the same Dart name (`additional_properties` →
/// `additionalProperties`): the map then takes a counter, as inline enums do.
String extraKeysField(Iterable<String> declared) {
  final taken = declared.toSet();
  var name = 'additionalProperties';
  for (var counter = 2; taken.contains(name); counter++) {
    name = 'additionalProperties$counter';
  }
  return name;
}

/// The model that declares a property, and the property, by spec name.
typedef _PropertyKey = (String, String);

/// The outcome of decoding a value: the [json] that was read, with date-times
/// as timestamps when it was read as authored, and a [trace] of the variants
/// chosen and the date-times found. [dateTimeVariant] is the variant holding
/// the value when that is a lone date-time.
typedef _Reading = ({Object? json, String trace, String? dateTimeVariant});

const _dateTimeTrace = 'date-time';

/// A generated class with fields. A null entry of [properties] stands for the
/// map of extra keys, whose values are read as [extraValues].
final class _Model {
  final String specName;
  final List<SchemaProperty?> properties;
  final Object? extraValues;
  final Set<String> _declared;

  _Model(this.specName, this.properties, this.extraValues)
    : _declared = {for (final p in properties.nonNulls) p.specName};

  bool declares(String key) => _declared.contains(key);
}

/// A date-time the spec spells [iso], sent as a timestamp.
final class _Timestamp {
  final String iso;

  const _Timestamp(this.iso);

  int get milliseconds => DateTime.parse(iso).millisecondsSinceEpoch;

  @override
  String toString() => '$milliseconds';
}

/// Applying the default [start] leads to applying it again.
final class _DefaultLoop implements Exception {
  final _PropertyKey start;

  const _DefaultLoop(this.start);
}

/// The decoder does not end, creates too many objects, or returns a value that
/// fails later on.
final class _Unreadable implements Exception {
  const _Unreadable();
}

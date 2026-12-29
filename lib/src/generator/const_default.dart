import '../model/schema_object.dart';
import '../name_registry/name_registry.dart';
import 'code_builder_helpers.dart';
import 'enum_entries.dart';
import 'strong_scalars.dart';

/// Writes a spec `default` as a Dart constant of the type generated for its
/// schema, for models and parameters alike.
///
/// Only values whose type fits have one: `String`, `bool`, the numbers, the
/// generated enums, and lists and maps of those (or empty). Parsed types
/// (date-times, URIs...), objects, unions and untyped values do not.
final class ConstDefaults {
  final NameRegistry registry;
  final StrongScalars scalars;

  /// Whether a schema accepts `null`, itself or through its aliases.
  final bool Function(SchemaObject schema) isNullable;

  const ConstDefaults({
    required this.registry,
    required this.scalars,
    required this.isNullable,
  });

  /// The constant [value] is for [schema], or null when there is none.
  String? literal(SchemaObject schema, Object? value) {
    if (value == null ||
        isUntypedSchema(schema) ||
        isClasslessValueUnion(schema)) {
      return null;
    }
    final result = _literal(schema, value);
    if (result == null) return null;
    // A collection has to say it is constant where it is a default value.
    return result.startsWith(RegExp(r'[\[{<]')) ? 'const $result' : result;
  }

  /// The constant the field of [property] defaults to: an optional property
  /// the caller sends, with a [literal] default.
  String? ofProperty(SchemaProperty property, {required bool isRequired}) =>
      isRequired || property.isWriteOnly || isBinarySchema(property.schema)
          ? null
          : literal(property.schema, property.constraints['default']);

  /// A list item or map value, or the whole default.
  String? _literal(SchemaObject schema, Object? value) {
    if (isCyclicRef(schema)) return null;
    if (value == null) return schema.isNullable ? 'null' : null;
    if (isUntypedSchema(schema)) return _json(value);
    return switch (schema) {
      PrimitiveSchema() => _primitive(schema, value),
      EnumSchema() => _enum(schema, value),
      ArraySchema(:final items) when value is List => _list(items, value),
      ObjectSchema(name: null) when value is Map => _map(schema, value),
      AllOfSchema(name: _?) => _wrapped(schema, value),
      _ => null,
    };
  }

  /// An `allOf` which only names an enum, an array or a primitive component:
  /// any other one has a class of its own.
  String? _wrapped(AllOfSchema schema, Object value) {
    final target = aliasTarget(schema);
    final isAlias = switch (target) {
      EnumSchema() || ArraySchema() => true,
      PrimitiveSchema() => target.name != null,
      _ => false,
    };
    return isAlias ? _literal(target, value) : null;
  }

  String? _primitive(PrimitiveSchema schema, Object value) {
    final PrimitiveSchema(primitiveType: type, :format) = schema;
    if (scalars.isStrong(type, format) ||
        format == 'date-time' && type == 'string' ||
        schema.isBinary) {
      return null;
    }
    return switch (type) {
      'string' when value is String => dartStringLiteral(value),
      'boolean' when value is bool => '$value',
      'integer' => _int(value),
      'number' when value is num => _double(value.toDouble()),
      numericPrimitiveType when value is int => '$value',
      numericPrimitiveType when value is double => _double(value),
      _ => null,
    };
  }

  String? _enum(EnumSchema schema, Object value) {
    bool matches(String wire) => switch (schema.enumType) {
      'integer' => value is num && int.tryParse(wire) == value,
      'number' => value is num && double.tryParse(wire) == value,
      'boolean' => value is bool && (wire == 'true') == value,
      _ => value == wire,
    };
    final entry = enumEntries(schema).where((e) => matches(e.wire)).firstOrNull;
    if (entry == null) return null;
    if (schema.name case final name?) {
      final className = registry.tryDartClassName(name);
      return className == null ? null : '$className.${entry.dart}';
    }
    // An enum with no class is its wire value.
    return switch (schema.enumType) {
      'integer' => _int(value),
      'number' => _double((value as num).toDouble()),
      'boolean' => '$value',
      _ => dartStringLiteral(entry.wire),
    };
  }

  String? _list(SchemaObject items, List<Object?> value) {
    final elements = [for (final item in value) _literal(items, item)];
    return elements.contains(null) ? null : '[${elements.join(', ')}]';
  }

  String? _map(ObjectSchema schema, Map<Object?, Object?> value) {
    final values = schema.additionalProperties;
    if (schema.properties.isEmpty && values is SchemaObject) {
      final entries = <String>[];
      for (final MapEntry(:key, value: member) in value.entries) {
        final literal = _literal(values, member);
        if (literal == null) return null;
        entries.add('${dartStringLiteral('$key')}: $literal');
      }
      return '{${entries.join(', ')}}';
    }
    // A map of raw JSON: what it declares must be what the spec writes.
    final declared = {for (final p in schema.properties) p.specName: p.schema};
    for (final MapEntry(:key, value: member) in value.entries) {
      final property = declared['$key'] ?? values;
      if (property is SchemaObject && _literal(property, member) == null) {
        return null;
      }
    }
    return _rawMap(value);
  }

  /// [value] as decoded JSON has it: untyped lists and maps.
  String _json(Object? value) => switch (value) {
    null => 'null',
    String() => dartStringLiteral(value),
    double() => _double(value),
    List() => '<dynamic>[${value.map(_json).join(', ')}]',
    Map() => '<String, dynamic>${_rawMap(value)}',
    _ => '$value',
  };

  String _rawMap(Map<Object?, Object?> value) =>
      '{${value.entries.map((e) => '${dartStringLiteral('${e.key}')}: ${_json(e.value)}').join(', ')}}';

  /// An integer, which may be written with a zero fraction.
  static String? _int(Object value) => switch (value) {
    int() => '$value',
    double()
        when value == value.truncateToDouble() &&
            value >= -9223372036854775808.0 &&
            value < 9223372036854775808.0 =>
      '${value.toInt()}',
    _ => null,
  };

  static String _double(double value) =>
      value.isNaN
          ? 'double.nan'
          : value.isInfinite
          ? (value.isNegative ? 'double.negativeInfinity' : 'double.infinity')
          : '$value';
}

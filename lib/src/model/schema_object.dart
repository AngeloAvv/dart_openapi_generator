import 'package:meta/meta.dart';

/// Base sealed class for all OpenAPI schema representations.
///
/// Public subtypes: [ObjectSchema], [EnumSchema], [PrimitiveSchema],
/// [ArraySchema], [AllOfSchema], [OneOfSchema], [NullSchema], [AnySchema].
///
/// Private sentinel: [_CyclicRefSchema] — emitted by [RefResolver]
/// when a `$ref` cycle is detected. Generators must check for this with
/// [isCyclicRef] and emit `late` or nullable Dart fields.
///
/// [name] holds the original component name when resolved from `$ref`
/// (e.g., `$ref: '#/components/schemas/Foo'` → `name = 'Foo'`).
/// Null for inline / anonymous schemas.
///
/// [isNullable] is normalized across OpenAPI 3.0 (`nullable: true`) and
/// 3.1/3.2 (`type: [T, null]`). Always use this field; never read `nullable`
/// directly from the raw spec map.
@immutable
sealed class SchemaObject {
  final String? name;
  final String? description;
  final bool isNullable;

  const SchemaObject({this.name, this.description, this.isNullable = false});
}

/// An OpenAPI `type: object` schema (or a schema with `properties` and no explicit type).
///
/// [properties] is a list of named, typed properties.
/// [required] is the list of property names declared required in the spec.
/// [additionalProperties] is typed [Object?]:
///   - `null`  → not specified
///   - `true`  → free-form map allowed (`Map<String, dynamic>`)
///   - `false` → no additional properties beyond declared ones
///   - [SchemaObject] → typed additional properties (`Map<String, T>`)
/// [hasOpenPatterns] is whether `patternProperties` describe some of the
/// undeclared keys and no typed `additionalProperties` describes the others:
/// another member of an `allOf` can then give them a type of its own.
@immutable
final class ObjectSchema extends SchemaObject {
  final List<SchemaProperty> properties;
  final List<String> required;
  final Object? additionalProperties; // bool | SchemaObject | null
  final bool hasOpenPatterns;

  const ObjectSchema({
    super.name,
    super.description,
    super.isNullable,
    required this.properties,
    required this.required,
    this.additionalProperties,
    this.hasOpenPatterns = false,
  });
}

/// An OpenAPI `enum` schema.
///
/// [enumType] is the underlying primitive type: `'string'`, `'integer'`, or `'number'`.
/// [values] preserves wire-value casing (do NOT normalise to Dart-friendly names here;
/// that is NameRegistry's job).
@immutable
final class EnumSchema extends SchemaObject {
  final String enumType;
  final List<dynamic> values;

  const EnumSchema({
    super.name,
    super.description,
    super.isNullable,
    required this.enumType,
    required this.values,
  });
}

/// [PrimitiveSchema.primitiveType] of a value that is an integer or a number.
///
/// Not an OpenAPI type: the parser gives it to the union of `integer` and
/// `number` (`anyOf: [{type: integer}, {type: number}]`, the same with
/// `oneOf`, or `type: [integer, number]`), which is what Pydantic and FastAPI
/// emit for `int | float`. Dart has that union built in: `num`.
const numericPrimitiveType = 'integer|number';

/// [PrimitiveSchema.format] of a base64 string: `format: byte`, or
/// `contentEncoding: base64`.
const base64Format = 'byte';

/// [PrimitiveSchema.format] of a `contentEncoding: base64url` string, written
/// with the URL-safe alphabet. Not an OpenAPI format: the parser gives it.
const base64UrlFormat = 'byte:url';

/// An OpenAPI primitive schema: `string`, `integer`, `number`, or `boolean`,
/// or the union of `integer` and `number` ([numericPrimitiveType]).
///
/// [format] captures `format: date-time`, `format: int64`, etc. May be null.
/// [contentMediaType] and [contentEncoding] are the OpenAPI 3.1 keywords
/// describing string content (`contentMediaType: image/png`).
@immutable
final class PrimitiveSchema extends SchemaObject {
  /// 'string' | 'integer' | 'number' | 'boolean' | [numericPrimitiveType]
  final String primitiveType;
  final String? format;
  final String? contentMediaType;
  final String? contentEncoding;

  const PrimitiveSchema({
    super.name,
    super.description,
    super.isNullable,
    required this.primitiveType,
    this.format,
    this.contentMediaType,
    this.contentEncoding,
  });

  /// Whether this is a base64 string, generated as bytes.
  bool get isBytes =>
      primitiveType == 'string' &&
      (format == base64Format || format == base64UrlFormat);

  /// Whether this is raw binary content: `format: binary` (OpenAPI 3.0), or a
  /// `contentMediaType` without a `contentEncoding` (OpenAPI 3.1 — with an
  /// encoding such as `base64`, the content is text).
  bool get isBinary =>
      primitiveType == 'string' &&
      (format == 'binary' ||
          (contentMediaType != null && contentEncoding == null && !isBytes));
}

/// An OpenAPI `type: array` schema.
///
/// [items] is the resolved element schema. Never null — OpenAPI requires `items`
/// for array schemas (parser throws [OpenApiParseException] if absent).
@immutable
final class ArraySchema extends SchemaObject {
  final SchemaObject items;

  const ArraySchema({
    super.name,
    super.description,
    super.isNullable,
    required this.items,
  });
}

/// An OpenAPI `allOf` composition schema.
///
/// [schemas] is the ordered list of resolved member schemas (after `$ref` resolution).
@immutable
final class AllOfSchema extends SchemaObject {
  final List<SchemaObject> schemas;

  /// Whether this model was created for an inline composed parameter.
  final bool isParameterModel;

  const AllOfSchema({
    this.isParameterModel = false,
    super.name,
    super.description,
    super.isNullable,
    required this.schemas,
  });
}

/// An OpenAPI `oneOf` (or `anyOf`, see [isAnyOf]) composition schema with an
/// optional discriminator.
///
/// [variants] is the list of resolved variant schemas (after `$ref` resolution).
/// [discriminatorPropertyName] is the value of `discriminator.propertyName`.
/// [discriminatorMapping] is the optional `discriminator.mapping` object.
/// [discriminatorDefaultMapping] is the spec name of the schema
/// `discriminator.defaultMapping` names: the variant a missing or unmapped
/// discriminator value decodes into.
/// Discriminator validation happens at parse time in SchemaParser,
/// not here.
@immutable
final class OneOfSchema extends SchemaObject {
  final List<SchemaObject> variants;

  /// Whether the spec declared this union with `anyOf` rather than `oneOf`.
  /// Both generate the same code; only the wording of its documentation
  /// differs.
  final bool isAnyOf;

  /// The composition keyword the spec used: `anyOf` or `oneOf`.
  String get keyword => isAnyOf ? 'anyOf' : 'oneOf';

  final String? discriminatorPropertyName;
  final Map<String, String>? discriminatorMapping;
  final String? discriminatorDefaultMapping;

  /// Original branch positions when null branches were removed.
  final List<int>? sourceIndices;

  /// What is declared beside the union (`properties`, `required`, `allOf`,
  /// ...) and so applies to every variant. The parser makes each object variant
  /// the `allOf` of itself and these.
  final List<SchemaObject> shared;

  /// The implicit discriminator value of the variants whose spec name is not
  /// it: the branch's component name for a variant made of it and [shared],
  /// `null` for an inline branch, which has none.
  final Map<String, String?> implicitNames;

  /// The discriminator value that selects the variant [specName] without a
  /// `mapping` entry.
  String? implicitNameOf(String specName) =>
      implicitNames.containsKey(specName) ? implicitNames[specName] : specName;

  const OneOfSchema({
    this.shared = const [],
    this.implicitNames = const {},
    this.sourceIndices,
    super.name,
    super.description,
    super.isNullable,
    this.isAnyOf = false,
    required this.variants,
    this.discriminatorPropertyName,
    this.discriminatorMapping,
    this.discriminatorDefaultMapping,
  });
}

/// An OpenAPI `type: null` schema (OpenAPI 3.1+ only).
///
/// Represents a standalone null schema. Not used for nullable fields (which
/// use [isNullable] on the enclosing schema); only emitted when the schema
/// itself IS the null type.
@immutable
final class NullSchema extends SchemaObject {
  const NullSchema({super.name, super.description});
}

/// A schema that does not constrain the type of its value: `{}`, or one with
/// only annotations (`title`, `description`) or `not`. It accepts any JSON
/// value and is generated as `Object?`, passed through unchanged.
@immutable
final class AnySchema extends SchemaObject {
  const AnySchema({super.name, super.description});
}

/// Sentinel subtype emitted by [RefResolver] when a `$ref` cycle is detected.
///
/// Represents a forward reference to a schema that is still being resolved.
/// Generators MUST check for this with [isCyclicRef] and emit `late` or
/// nullable Dart fields to handle the recursive type correctly.
///
/// Private — not exported from the library. Only [RefResolver] constructs it;
/// downstream code pattern-matches on [SchemaObject] sealed subtypes and
/// must include a case for [_CyclicRefSchema].
@immutable
// ignore: unused_element
final class _CyclicRefSchema extends SchemaObject {
  /// The JSON pointer of the schema being referenced cyclically.
  /// Example: `/components/schemas/User`
  final String refPointer;

  /// The spec name of the target when it is not the last segment of
  /// [refPointer] (a schema reached through a non-component pointer).
  final String? targetName;

  // ignore: unused_element
  const _CyclicRefSchema({
    required this.refPointer,
    this.targetName,
    super.isNullable,
    // ignore: unused_element_parameter
    super.name,
  });
}

/// A named, typed property within an [ObjectSchema] or [AllOfSchema].
///
/// [specName] is the original property name from the spec (may be snake_case,
/// kebab-case, camelCase, etc.). NameRegistry converts this to a Dart field name.
/// [isRequired] reflects whether this property appears in the parent schema's
/// `required` array. [isReadOnly] and [isWriteOnly] reflect the `readOnly` and
/// `writeOnly` keywords: the property only travels from the server to the
/// client, or the other way round.
/// [constraints] holds the validation keywords declared on the property's
/// schema (`minimum`, `pattern`, `minItems`, ...), keyword → raw value, in
/// the order the spec lists them. They are documentation only: nothing
/// enforces them.
@immutable
final class SchemaProperty {
  final String specName;
  final SchemaObject schema;
  final bool isRequired;
  final Map<String, Object> constraints;
  final bool isReadOnly;
  final bool isWriteOnly;

  /// The `description` written on the property itself, next to its type or
  /// `$ref`; never the description of a referenced component schema.
  final String? description;

  const SchemaProperty({
    required this.specName,
    required this.schema,
    required this.isRequired,
    this.constraints = const {},
    this.isReadOnly = false,
    this.isWriteOnly = false,
    this.description,
  });
}

/// Package-private factory for creating [_CyclicRefSchema] sentinels.
///
/// Only [RefResolver] should call this. The returned [SchemaObject] carries
/// [refPointer] so generators can detect recursive types and emit `late` fields.
SchemaObject createCyclicRef(String refPointer, {String? targetName}) =>
    _CyclicRefSchema(refPointer: refPointer, targetName: targetName);

/// Returns `true` if [schema] is a cyclic-ref sentinel emitted by [RefResolver].
///
/// Use this to detect recursive fields without naming the private
/// [_CyclicRefSchema] type. Code outside this library cannot name [_CyclicRefSchema]
/// in a switch arm due to Dart's library privacy rules.
bool isCyclicRef(SchemaObject schema) => schema is _CyclicRefSchema;

/// The exact target of a back-reference. Aliases may share its public name.
String? cyclicRefPointer(SchemaObject schema) =>
    schema is _CyclicRefSchema ? schema.refPointer : null;

/// Copies a cyclic reference while preserving its target.
SchemaObject cyclicRefWithNullability(SchemaObject schema, bool isNullable) {
  final ref = schema as _CyclicRefSchema;
  return _CyclicRefSchema(
    refPointer: ref.refPointer,
    targetName: ref.targetName,
    name: ref.name,
    isNullable: isNullable,
  );
}

/// Returns the target spec name for a cyclic-ref sentinel.
///
/// Example: a sentinel for `/components/schemas/User` returns `'User'`.
/// Only call this when [isCyclicRef(schema)] is `true`.
String cyclicRefTargetName(SchemaObject schema) {
  assert(
    schema is _CyclicRefSchema,
    'cyclicRefTargetName called on non-cyclic schema: $schema',
  );
  final s = schema as _CyclicRefSchema;
  return s.targetName ?? s.refPointer.split('/').last;
}

/// Whether [schema] is a base64 string (see [PrimitiveSchema.isBytes]), or an
/// alias of one.
bool isBytesSchema(SchemaObject schema) => switch (aliasTarget(schema)) {
  PrimitiveSchema(:final isBytes) => isBytes,
  _ => false,
};

/// Whether [schema] is raw binary content (see [PrimitiveSchema.isBinary]),
/// an array of it, or an alias of either.
bool isBinarySchema(SchemaObject schema) => switch (aliasTarget(schema)) {
  PrimitiveSchema(:final isBinary) => isBinary,
  ArraySchema(:final items) => switch (aliasTarget(items)) {
    PrimitiveSchema(:final isBinary) => isBinary,
    _ => false,
  },
  _ => false,
};

/// Whether [schema] is a `oneOf` with an untyped branch: that branch holds
/// whatever value arrives, `null` included, so the union decodes `null` too.
bool unionAdmitsNull(SchemaObject schema) =>
    schema is OneOfSchema && schema.variants.any(isUntypedSchema);

/// Whether [schema] accepts any JSON value: an [AnySchema], or an `allOf`
/// wrapping only untyped schemas (`Alias: {allOf: [{$ref: Anything}]}`). Neither has a
/// class: the value is passed through as an `Object?`.
bool isUntypedSchema(SchemaObject schema) =>
    _isUntypedSchema(schema, Map<SchemaObject, bool>.identity());

// Memoized by identity: a shared member of several `allOf` is classified once.
bool _isUntypedSchema(SchemaObject schema, Map<SchemaObject, bool> memo) {
  final cached = memo[schema];
  if (cached != null) return cached;
  final result = switch (schema) {
    AnySchema() => true,
    AllOfSchema(:final schemas) =>
      schemas.isNotEmpty &&
          schemas.every((member) => _isUntypedSchema(member, memo)),
    _ => false,
  };
  memo[schema] = result;
  return result;
}

/// Whether [schema] is an inline union with a branch that is not an object.
///
/// Where such a union has no class to decode into (a parameter, a list item, a
/// map value), it is an `Object?`: the value may not be a `Map`. An inline
/// request or response body is different: it gets a class of its own.
bool isClasslessValueUnion(SchemaObject schema) =>
    schema is OneOfSchema &&
    schema.name == null &&
    schema.variants.any(_isValueBranch);

bool _isValueBranch(SchemaObject variant) {
  if (variant is ObjectSchema || variant is NullSchema) return false;
  if (variant is! AllOfSchema) return true;
  // A one-member `allOf` around a value is that value.
  final target = aliasTarget(variant);
  return target is! ObjectSchema &&
      target is! AllOfSchema &&
      target is! NullSchema &&
      target is! _CyclicRefSchema;
}

/// Whether a value of [schema], a union, may be a JSON list, a JSON map or a
/// single value.
({bool list, bool map, bool scalar}) unionShapes(SchemaObject schema) {
  final seen = Set<SchemaObject>.identity();
  var list = false;
  var map = false;
  var scalar = false;
  void visit(SchemaObject schema) {
    switch (aliasTarget(schema)) {
      case final OneOfSchema union:
        if (seen.add(union)) union.variants.forEach(visit);
      case ArraySchema():
        list = true;
      case ObjectSchema() || AllOfSchema():
        map = true;
      // Anything the target of the cycle is.
      case _CyclicRefSchema():
        list = map = scalar = true;
      case NullSchema():
        break;
      case PrimitiveSchema() || EnumSchema() || AnySchema():
        scalar = true;
    }
  }

  visit(schema);
  return (list: list, map: map, scalar: scalar);
}

/// Follow single-member aliases without flattening object compositions.
SchemaObject aliasTarget(SchemaObject schema) => switch (schema) {
  AllOfSchema(schemas: [final member]) => aliasTarget(member),
  _ => schema,
};

/// [schema] without the one-member `allOf` a reference is parsed into
/// (`allOf: [$ref]`, `anyOf: [$ref, null]`), which has no name or the one of its
/// target. A component that wraps another has a name of its own and is kept.
/// The nullability of the wrapper is not carried over.
SchemaObject referencedSchema(SchemaObject schema) => switch (schema) {
  AllOfSchema(:final name, schemas: [final member])
      when name == null || name == member.name =>
    referencedSchema(member),
  _ => schema,
};

/// Whether [schema] is an array, or an alias of one in [schemas]: an alias
/// inside a cycle only holds the cyclic reference to its target.
bool isArrayComponent(SchemaObject schema, Map<String, SchemaObject> schemas) {
  final seen = <String>{};
  var target = aliasTarget(schema);
  while (isCyclicRef(target)) {
    final name = cyclicRefTargetName(target);
    final next = schemas[name];
    if (next == null || !seen.add(name)) return false;
    target = aliasTarget(next);
  }
  return target is ArraySchema;
}

/// Whether [schema] accepts `null`, itself or through the one-member `allOf`
/// wrappers it is an alias with. An alias inside a cycle only holds the cyclic
/// reference to its target, which is looked up in [schemas].
bool isNullableThroughAliases(
  SchemaObject schema, [
  Map<String, SchemaObject> schemas = const {},
]) {
  final seen = <String>{};
  var current = schema;
  while (!current.isNullable) {
    if (current case AllOfSchema(schemas: [final member])) {
      // A reference made nullable where it is used says so itself.
      if (!isCyclicRef(member) || member.isNullable) {
        current = member;
        continue;
      }
      final name = cyclicRefTargetName(member);
      final next = schemas[name];
      if (next != null && seen.add(name)) {
        current = next;
        continue;
      }
    }
    return false;
  }
  return true;
}

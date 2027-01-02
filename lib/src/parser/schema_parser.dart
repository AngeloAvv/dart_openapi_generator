import 'dart:collection';
import 'dart:convert';

import '../decimal_type.dart';
import '../model/all_of_flattening.dart';
import '../model/openapi_parse_exception.dart';
import '../model/schema_object.dart';
import '../name_registry/name_converter.dart';
import 'ref_resolver.dart';
import 'source_map.dart';

/// Parses raw [Map<String, dynamic>] spec maps into [SchemaObject] instances.
///
/// Implements the discrimination rules from OpenAPI 3.x § Schema Object:
///   1. `$ref` key → resolve the target and apply use-site annotations; from
///      3.1, with schema keywords beside it, it is an `allOf` member
///   2. `anyOf` key → [OneOfSchema] (see [_parseUnion])
///   3. `oneOf` key → [OneOfSchema] (with optional discriminator validation)
///   4. `allOf` key → [AllOfSchema]
///   5. `enum` key → [EnumSchema]
///   6. `type == 'null'` → [NullSchema] (3.1+ only)
///   7. `type == 'array'` or `items` key → [ArraySchema]
///   8. `type == 'object'` or `properties` key or type absent (not enum) → [ObjectSchema]
///   9. Primitive types (`string`, `integer`, `number`, `boolean`) → [PrimitiveSchema]
///
/// Nullable normalization:
///   - 3.0: `nullable: true` → `isNullable: true`
///   - 3.1/3.2: `type: [T, 'null']` → `isNullable: true`, extract T as effective type
///   - Both present simultaneously → throw [OpenApiParseException]
///   - `type: [A, B]` without `enum` → an `anyOf` of the schema once per type
///
/// A schema without `type` but with `const` is typed after its value.
///
/// Inline schemas:
///   The inline objects, unions and enums of a named schema are named after
///   their position (`<Owner><Property>`, see [_nameInline]) and generated like
///   components. The hoisted schemas are exposed through [hoistedSchemas]; the
///   caller registers them next to the component schemas.
///
/// One instance per parse invocation. Holds a [RefResolver] for `$ref` delegation.
final class SchemaParser {
  final SourceMap _sourceMap;
  final RefResolver _refResolver;

  /// Hoisted schemas by their owner and position in it, so that a schema
  /// parsed twice (once as a component, once through a `$ref`) hoists once.
  final _hoistedByKey = <(String, String), SchemaObject>{};

  /// Every hoisted schema by its spec name.
  final _hoisted = <String, SchemaObject>{};

  /// Where each inline schema was declared: composing or collapsing schemas
  /// moves them away from their position in the spec.
  final _declaredAt = Expando<String>();

  /// What could not be represented in the generated code.
  final warnings = <String>{};

  /// Whether the fields of a parameter model are being named: they belong to
  /// its operation, even when the parameter is shared.
  bool _namingParameter = false;

  /// PascalCase forms of every name taken so far (a component schema or an
  /// earlier hoisted schema): two spec names with the same PascalCase form would
  /// be the same Dart class.
  final Set<String> _takenClassNames;

  final String specVersion;
  final DecimalType decimalType;

  /// [reservedNames] are the component names a hoisted schema must avoid.
  SchemaParser(
    this._sourceMap,
    this._refResolver, {
    Set<String> reservedNames = const {},
    this.specVersion = '3.0',
    this.decimalType = DecimalType.decimal,
  }) : _takenClassNames = {...reservedNames.map(toPascalCase)} {
    // Wire the mutual dependency
    _refResolver.bindParser(this);
  }

  /// Takes [names] out of the spec names a `$ref` pointer or a hoisted schema may
  /// be given: the names of models generated for inline operation bodies.
  void reserveClassNames(Iterable<String> names) {
    _takenClassNames.addAll(names.map(toPascalCase));
  }

  /// Whether [name] would be the class of a schema named so far.
  bool isClassNameTaken(String name) =>
      _takenClassNames.contains(toPascalCase(name));

  /// A spec name for a schema reached through a `$ref` pointer: [base] in
  /// PascalCase, suffixed with a counter while the name is taken.
  String allocateClassName(String base) {
    return _claimName(toPascalCase(base));
  }

  /// The inline schemas given a name so far, by spec name.
  Map<String, SchemaObject> get hoistedSchemas => Map.unmodifiable(_hoisted);

  /// Complete inheritance in named components and the inline models they
  /// contributed together, before operations start looking them up.
  void completeAllOf(Map<String, SchemaObject> components) {
    _refResolver.completeAllOf(components, _hoisted);
    _hoistedByKey.updateAll((_, schema) => _hoisted[schema.name] ?? schema);
  }

  /// Parses [raw] at [jsonPointer] into a [SchemaObject].
  ///
  /// [name] is optional component name when resolved from `$ref`;
  /// pass `null` for inline schemas.
  ///
  /// [owner] names the schema when it has no [name] of its own (the inline body
  /// of an operation), and is the prefix of the inline schemas it contains.
  SchemaObject parse(
    Map<String, dynamic> raw,
    String jsonPointer, {
    String? name,
    String? owner,
  }) {
    final schema = parseWithName(raw, jsonPointer, name);
    return owner == null || schema.name != null
        ? schema
        : _nameMembers(unwrapInlineUnion(schema), owner);
  }

  /// The documentation of the schema [raw]: its `description`, or, for a
  /// component schema ([name] is set), its `title` when it has none.
  static String? _descriptionOf(Map<String, dynamic> raw, String? name) {
    final description = raw['description'];
    if (description is String && description.trim().isNotEmpty) {
      return description;
    }
    final title = raw['title'];
    if (name != null && title is String && title.trim().isNotEmpty) {
      return title;
    }
    return null;
  }

  /// Keywords that add to the schema a `$ref` points at, from OpenAPI 3.1.
  static const _refSiblingKeywords = {
    'properties',
    'required',
    'allOf',
    'oneOf',
    'anyOf',
    'additionalProperties',
    'patternProperties',
  };

  /// Whether [raw] is a `$ref` with keywords beside it that apply together
  /// with the referenced schema. OpenAPI 3.0 ignores them.
  bool extendsRef(Map raw) =>
      raw[r'$ref'] is String &&
      !specVersion.startsWith('3.0') &&
      raw.keys.any(_refSiblingKeywords.contains);

  /// The schema object [raw] at [pointer] stands for: `true` is `{}`, and
  /// `false`, which no value matches, is an error wherever it cannot be left
  /// out.
  Map<String, dynamic> schemaMap(Object? raw, String pointer) {
    if (raw == true) return {};
    if (raw is Map) return Map<String, dynamic>.from(raw);
    throw OpenApiParseException(
      raw == false
          ? 'The boolean schema `false` matches no value, so nothing can be '
              'generated for it here.'
          : 'A schema must be an object or a boolean, not `$raw`.',
      jsonPointer: pointer,
      sourceSpan: _sourceMap.spanAt(pointer),
    );
  }

  /// The members [raw] composes, with their pointers: those of its `allOf`,
  /// after the schema of a `$ref` beside them.
  List<(Object?, String)> _members(Map<String, dynamic> raw, String pointer) {
    final allOf = raw['allOf'];
    if (raw.containsKey('allOf') && (allOf is! List || allOf.isEmpty)) {
      throw OpenApiParseException(
        '"allOf" must be a non-empty list of schemas.',
        jsonPointer: '$pointer/allOf',
        sourceSpan: _sourceMap.spanAt('$pointer/allOf'),
      );
    }
    return [
      if (raw[r'$ref'] case final String ref) ({r'$ref': ref}, pointer),
      if (allOf is List)
        for (final (i, member) in allOf.indexed) (member, '$pointer/allOf/$i'),
    ];
  }

  static String? _useSiteDescription(Map raw) =>
      (raw['description'] ?? (raw[r'$ref'] is String ? raw['summary'] : null))
          as String?;

  /// Internal entry point used by [RefResolver] to pass the resolved component name.
  SchemaObject parseWithName(
    Map<String, dynamic> raw,
    String jsonPointer,
    String? name,
  ) {
    final schema = _parse(raw, jsonPointer, name);
    // The name of an alias is the one of its target, which named its own.
    return name == null ||
            schema.name != name ||
            raw[r'$ref'] is String && !extendsRef(raw)
        ? schema
        : _nameMembers(schema, name);
  }

  /// Parses [raw], leaving the inline schemas it contains without a name.
  SchemaObject _parse(
    Map<String, dynamic> raw,
    String jsonPointer,
    String? name, {
    bool inherit = false,
    bool isParameter = false,
  }) {
    final schema = _parseKeywords(
      raw,
      jsonPointer,
      name,
      inherit: inherit,
      isParameter: isParameter,
    );
    if (schema.name == null) _declaredAt[schema] = jsonPointer;
    return schema;
  }

  SchemaObject _parseKeywords(
    Map<String, dynamic> raw,
    String jsonPointer,
    String? name, {
    required bool inherit,
    required bool isParameter,
  }) {
    // Resolve the target without changing the schema shared by other uses.
    final ref = raw[r'$ref'];
    if (ref is String && !extendsRef(raw)) {
      final target = _refResolver.resolve(ref, jsonPointer, inherit: inherit);
      return _rebuild(
        target,
        description: _useSiteDescription(raw) ?? target.description,
        isNullable: target.isNullable || raw['nullable'] == true,
      );
    }

    // 2. anyOf, oneOf → OneOfSchema, with an `allOf` beside them (see
    // _parseUnion)
    for (final keyword in const ['anyOf', 'oneOf']) {
      if (raw.containsKey(keyword)) {
        return _parseUnion(raw, jsonPointer, name, keyword);
      }
    }

    // 3. allOf, or keywords beside a `$ref` → AllOfSchema
    if (raw.containsKey('allOf') || ref is String) {
      return _parseAllOf(raw, jsonPointer, name, isParameter: isParameter);
    }

    final type =
        raw['type'] ??
        (raw.containsKey('const')
            ? switch (raw['const']) {
              null => 'null',
              bool() => 'boolean',
              int() => 'integer',
              num() => 'number',
              String() => 'string',
              List() => 'array',
              Map() => 'object',
              _ => null,
            }
            : null);

    // Handle 3.1/3.2 type arrays: type: [T, 'null'] — extract effective type for dispatch
    // NOTE: normalise BEFORE the enum branch so that nullable 3.1 enums
    // (e.g. {type: ['string','null'], enum: [...]}) are detected correctly.
    String? effectiveType;
    bool isNullable;
    if (type is List) {
      final normalized = _normalizeTypeArray(type, raw, jsonPointer);
      effectiveType = normalized.$1;
      isNullable = normalized.$2 || raw['nullable'] == true;
      final types = type.where((value) => value != 'null').toSet().toList();
      if (types.length > 1 &&
          _numericTypeOf(types) == null &&
          !raw.containsKey('enum')) {
        return _parseUnion(
          {
            'description': _descriptionOf(raw, name),
            'anyOf': [
              for (final member in types)
                {
                  ...raw,
                  'type': member,
                  'nullable': false,
                  // `items` is optional in JSON Schema: without it the array
                  // member holds any value.
                  if (member == 'array' && !raw.containsKey('items'))
                    'items': <String, dynamic>{},
                },
              if (isNullable) {'type': 'null'},
            ],
          },
          jsonPointer,
          name,
          'anyOf',
        );
      }
      if (types.isEmpty && type.contains('null')) effectiveType = 'null';
      // Only an enum gets here with several types: its values say which one
      // its constants have.
      if (types.length > 1 &&
          _numericTypeOf(types) == null &&
          (raw['enum'] as List?)?.any((v) => v != null) == true) {
        effectiveType = null;
      }
    } else {
      effectiveType = type as String?;
      isNullable = raw['nullable'] == true;
    }

    // 5. enum → EnumSchema (check BEFORE type check; enum coexists with type:string)
    if (raw.containsKey('enum')) {
      final members = raw['enum'];
      final onlyNull =
          members is List &&
          members.isNotEmpty &&
          members.every((v) => v == null);
      if (!onlyNull || _typeAllowsNull(effectiveType, isNullable: isNullable)) {
        // `enum: [null]` has no constant to generate: it is the null schema.
        if (onlyNull) {
          return NullSchema(
            name: name,
            description: raw['description'] as String?,
          );
        }
        return _parseEnum(
          raw,
          jsonPointer,
          name,
          effectiveType,
          isNullable,
          // Several types leave no effective one, yet may still exclude null.
          excludesNull: type is List && !isNullable,
        );
      }
      // `type: integer, enum: [null]`: the type excludes the only member, so
      // the enum constrains nothing satisfiable. Parse the type on its own.
    }

    // Reject mixed nullable styles (redundant check for non-List case caught in _normalizeTypeArray)
    if (raw['nullable'] == true && type is List && (type).contains('null')) {
      throw OpenApiParseException(
        'Mixed nullable styles detected: both "nullable: true" (OpenAPI 3.0) and '
        '"type: [T, null]" (OpenAPI 3.1) are present on the same schema. '
        'Use one style consistently.',
        jsonPointer: jsonPointer,
        sourceSpan: _sourceMap.spanAt(jsonPointer),
      );
    }

    // 6. type: null (3.1+ standalone null schema) → NullSchema
    if (effectiveType == 'null') {
      return NullSchema(name: name, description: _descriptionOf(raw, name));
    }

    // 7. type: array OR items key present → ArraySchema. `prefixItems` alone
    // does not make an untyped schema an array: it allows other values.
    if (effectiveType == 'array' ||
        (effectiveType == null && raw.containsKey('items'))) {
      // An array `const` needs no `items`, even where OpenAPI 3.0 requires it.
      return _parseArray(
        raw.containsKey('const') && !raw.containsKey('items')
            ? {...raw, 'items': <String, dynamic>{}}
            : raw,
        jsonPointer,
        name,
        isNullable,
      );
    }

    // 8a. nothing constrains the type → AnySchema (`Object?`)
    if (effectiveType == null && !_hasStructure(raw)) {
      return AnySchema(name: name, description: _descriptionOf(raw, name));
    }

    // 8. type: object OR properties present OR no type (implicit object) → ObjectSchema
    // IMPORTANT: type==null with no enum/array/oneOf/allOf = implicit object (Pitfall 6)
    if (effectiveType == 'object' ||
        (effectiveType == null &&
            !raw.containsKey('enum') &&
            !raw.containsKey('oneOf') &&
            !raw.containsKey('allOf'))) {
      return _parseObject(raw, jsonPointer, name, isNullable);
    }

    // 9. Primitive types (and `type: [integer, number]`, see
    // _normalizeTypeArray)
    const primitives = {'string', 'integer', 'number', 'boolean'};
    if (effectiveType != null &&
        (primitives.contains(effectiveType) ||
            (type is List && effectiveType == numericPrimitiveType))) {
      return PrimitiveSchema(
        name: name,
        description: _descriptionOf(raw, name),
        primitiveType: effectiveType,
        format: _formatOf(raw, effectiveType),
        contentMediaType: raw['contentMediaType'] as String?,
        contentEncoding: raw['contentEncoding'] as String?,
        isNullable: isNullable,
      );
    }

    throw OpenApiParseException(
      'Unknown or unsupported schema type: "$effectiveType". '
      'Expected one of: object, array, string, integer, number, boolean, null, '
      'or a composition keyword (allOf, oneOf, anyOf).',
      jsonPointer: '$jsonPointer/type',
      sourceSpan: _sourceMap.spanAt('$jsonPointer/type'),
    );
  }

  // --- Private helpers ---

  /// Keywords that say what a schema without `type` describes: an object, an
  /// array, a constant. A schema with none of them accepts any value.
  static const _structuralKeywords = {
    'properties',
    'additionalProperties',
    'patternProperties',
    'required',
    'items',
    'prefixItems',
    'enum',
    'const',
    'oneOf',
    'allOf',
    'anyOf',
    r'$ref',
  };

  bool _hasStructure(Map<String, dynamic> raw) =>
      raw.keys.any(_structuralKeywords.contains);

  SchemaObject _parseAllOf(
    Map<String, dynamic> raw,
    String pointer,
    String? name, {
    bool isParameter = false,
  }) {
    final members = _members(raw, pointer);
    // `properties`, `patternProperties` and a typed `additionalProperties`
    // declared beside the `allOf` are one more object member. It goes
    // first, so that on a name conflict its property is the one kept when the members
    // are merged. A `required`-only sibling adds no fields but still makes
    // inherited ones required. A boolean `additionalProperties` adds nothing
    // by itself. When no member is an object (an alias of an enum, a primitive
    // or an array) the siblings are ignored, so the alias keeps being typed as
    // the schema it references.
    // Beside a `$ref`, `additionalProperties: true` opens the referenced schema.
    final siblingRequired = raw['required'];
    final addsFields = _addsFields(raw);
    final addsMembers =
        addsFields ||
        (siblingRequired is List && siblingRequired.isNotEmpty) ||
        raw[r'$ref'] is String && raw['additionalProperties'] == true;
    // Siblings that only declare the schema an object (`type: object`, a
    // boolean `additionalProperties`, an empty `properties`) add no member of
    // their own, but keep an `allOf` of only untyped members an object class
    // instead of an untyped alias.
    final rawType = raw['type'];
    final normalizedType =
        rawType is List ? _normalizeTypeArray(rawType, raw, pointer) : null;
    final effectiveType = normalizedType != null ? normalizedType.$1 : rawType;
    // With a `$ref` beside them, every part has to let `null` through.
    final allOfNullable =
        raw[r'$ref'] is String
            ? _admitsNull(raw, pointer, {}) ?? false
            : raw['nullable'] == true || normalizedType?.$2 == true;
    final definesObject =
        effectiveType == 'object' ||
        raw.containsKey('additionalProperties') ||
        raw.containsKey('properties') ||
        _patternsOf(raw) != null ||
        raw.containsKey('required');
    // A single-reference inline wrapper keeps its component's public type,
    // unless it is not a parameter and declares properties of its own. Keywords
    // beside a `$ref` without an `allOf` combine with it instead (see below).
    final besideRef = raw[r'$ref'] is String && !raw.containsKey('allOf');
    final wrapsReference = switch (members) {
      [(final Map member, _)] => !besideRef && member[r'$ref'] is String,
      _ => false,
    };
    final hasSiblings =
        (name != null || !wrapsReference || (!isParameter && addsFields)) &&
        (addsMembers || definesObject);
    final sibling = hasSiblings ? _parseSibling(raw, pointer) : null;
    final schemas = [
      for (final (member, memberPointer) in members)
        _parse(
          schemaMap(member, memberPointer),
          memberPointer,
          null,
          inherit: true,
        ),
    ];
    // An untyped member constrains nothing, so beside siblings it is dropped
    // and the siblings stay the object; alone it keeps the alias untyped.
    final untypedMembers = schemas.where(isUntypedSchema).toList();
    final composesObject = schemas.any(
      (schema) =>
          schema is ObjectSchema ||
          // Keep the siblings until the in-progress base is complete.
          isCyclicRef(schema) ||
          (schema is OneOfSchema && schema.shared.isNotEmpty) ||
          (schema is AllOfSchema && !isUntypedSchema(schema)),
    );
    if (sibling != null &&
        (addsMembers
            ? composesObject || untypedMembers.isNotEmpty
            : !composesObject && untypedMembers.isNotEmpty)) {
      schemas.removeWhere(untypedMembers.contains);
      schemas.insert(0, sibling);
    }
    // An inline `$ref` whose siblings would change nothing in a class, or have
    // no class to change, is the plain reference.
    if (name == null && besideRef) {
      final target = schemas.last;
      if (switch (schemas.length) {
        1 => !identical(target, sibling),
        _ =>
          allOfNullable == isNullableThroughAliases(target) &&
              _addsNothing(target, [schemas.first], null, pointer),
      }) {
        return _parseKeywords(
          {...raw}..removeWhere((k, _) => _refSiblingKeywords.contains(k)),
          pointer,
          name,
          inherit: false,
          isParameter: isParameter,
        );
      }
    }
    _combinePatterns(schemas, pointer);
    // A component that only wraps an inline enum is that enum: an object class
    // would have no fields to hold the wire value.
    if (name != null && schemas.length == 1) {
      if (schemas.single case final EnumSchema member
          when member.name == null) {
        return EnumSchema(
          name: name,
          description: _descriptionOf(raw, name),
          isNullable: allOfNullable || member.isNullable,
          enumType: member.enumType,
          values: member.values,
        );
      }
    }
    // OpenAPI 3.0 nullable $ref wrapper: { type: object, allOf: [{$ref}], nullable: true }
    // When allOf has exactly one entry that resolved to a named schema, propagate
    // the resolved name and outer nullable flag so _dartType/fromJson/toJson
    // can emit the correct class name instead of 'dynamic'.
    // A branch of a union that only extends it is still a class of its own,
    // not another name for the union.
    if (schemas.length == 1 &&
        schemas.first.name != null &&
        !_isBranch(name, schemas.first)) {
      return AllOfSchema(
        name: schemas.first.name,
        description: _descriptionOf(raw, name),
        schemas: schemas,
        isNullable: allOfNullable,
      );
    }
    return AllOfSchema(
      name: name,
      description: _descriptionOf(raw, name),
      schemas: schemas,
      isNullable: allOfNullable,
    );
  }

  /// Whether the schema [raw] at [pointer] lets `null` through; null when
  /// nothing in it says either way. It does when a part says so and none rules
  /// it out.
  bool? _admitsNull(Object? raw, String pointer, Set<String> seen) {
    if (raw == false) return false;
    if (raw is! Map) return null;
    if (raw['nullable'] == true) return true;
    bool? every(List<bool?> parts) =>
        parts.contains(false)
            ? false
            : parts.contains(true)
            ? true
            : null;
    final parts = <bool?>[
      if (raw['type'] case final Object type)
        type == 'null' || type is List && type.contains('null'),
      if (raw['enum'] case final List values) values.contains(null),
      if (raw['allOf'] case final List members)
        for (final (i, member) in members.indexed)
          _admitsNull(member, '$pointer/allOf/$i', seen),
    ];
    if (raw[r'$ref'] case final String ref) {
      final target = _refResolver.location(ref, pointer);
      if (seen.add(target)) {
        parts.add(
          _admitsNull(_refResolver.valueAt(target, pointer), target, seen),
        );
        // Only a cycle is skipped: another branch may reference the target too.
        seen.remove(target);
      }
    }
    for (final key in const ['anyOf', 'oneOf']) {
      if (raw[key] case final List branches) {
        final any = [
          for (final (i, branch) in branches.indexed)
            _admitsNull(branch, '$pointer/$key/$i', seen),
        ];
        parts.add(
          any.contains(true)
              ? true
              : any.every((v) => v == false)
              ? false
              : null,
        );
      }
    }
    return every(parts);
  }

  /// Whether the component [name] is a branch of [union], which has keywords
  /// beside its branches.
  static bool _isBranch(String? name, SchemaObject union) =>
      name != null &&
      union is OneOfSchema &&
      union.shared.isNotEmpty &&
      union.variants.any(
        (v) => (isCyclicRef(v) ? cyclicRefTargetName(v) : v.name) == name,
      );

  /// Makes every object variant of the unions in [schemas] the `allOf` of
  /// itself and what is declared beside the union, and settles the implicit
  /// discriminator value of each variant. Run once everything is parsed: a
  /// variant can extend the union it is a branch of.
  Map<String, SchemaObject> applyShared(Map<String, SchemaObject> schemas) {
    final result = {...schemas};
    // By union name: its aliases get the same variants.
    final applied = <String, OneOfSchema>{};
    for (final MapEntry(:key, value: union) in schemas.entries) {
      if (union is! OneOfSchema ||
          (union.shared.isEmpty && union.discriminatorPropertyName == null)) {
        continue;
      }
      final owner = union.name ?? key;
      final done = applied[owner] ??= _applyShared(union, owner, result);
      _hoisted.forEach(
        (name, schema) => result.putIfAbsent(name, () => schema),
      );
      result[key] = OneOfSchema(
        name: union.name,
        description: union.description,
        isNullable: union.isNullable,
        isAnyOf: union.isAnyOf,
        sourceIndices: union.sourceIndices,
        shared: union.shared,
        discriminatorPropertyName: union.discriminatorPropertyName,
        variants: done.variants,
        implicitNames: done.implicitNames,
        discriminatorMapping: done.discriminatorMapping,
        discriminatorDefaultMapping: done.discriminatorDefaultMapping,
      );
    }
    return result;
  }

  /// [union], named [owner], with its variants composed (see [applyShared]).
  /// The composed ones are added to [schemas].
  OneOfSchema _applyShared(
    OneOfSchema union,
    String owner,
    Map<String, SchemaObject> schemas,
  ) {
    final variants = <SchemaObject>[];
    final implicitNames = <String, String?>{};
    final renamed = <String, String>{};
    for (final (i, variant) in union.variants.indexed) {
      final name =
          isCyclicRef(variant) ? cyclicRefTargetName(variant) : variant.name;
      final isInline = name == null || _hoisted.containsKey(name);
      if (isInline && name != null) implicitNames[name] = null;
      if (union.shared.isEmpty) {
        variants.add(variant);
        continue;
      }
      final target = schemas[name] ?? variant;
      if (_extends(target, owner)) {
        variants.add(target);
        continue;
      }
      if (isCyclicRef(target) || !_isObjectLike(target)) {
        warnings.add(_notMerged('Variant ${name ?? i} of "$owner"'));
        variants.add(variant);
        continue;
      }
      final at = '#/components/schemas/$owner';
      if (_addsNothing(
        target,
        union.shared,
        union.discriminatorPropertyName,
        at,
      )) {
        variants.add(target);
        continue;
      }
      // An inline branch keeps its name, a referenced one stays as it is.
      final composed =
          isInline && name != null
              ? name
              : allocateClassName(
                '$owner${name == null ? 'Variant$i' : toPascalCase(name)}',
              );
      final composite = AllOfSchema(
        name: composed,
        description: target.description,
        isNullable: target.isNullable,
        schemas: _compose(target, union.shared, at, composed),
      );
      schemas[composed] = composite;
      variants.add(composite);
      implicitNames[composed] = isInline ? null : name;
      if (!isInline) renamed[name] = composed;
    }

    String rename(String target) {
      final last = target.split('/').last;
      return renamed[schemas[last]?.name ?? last] ?? target;
    }

    return OneOfSchema(
      variants: variants,
      implicitNames: implicitNames,
      discriminatorMapping: union.discriminatorMapping?.map(
        (value, target) => MapEntry(value, rename(target)),
      ),
      discriminatorDefaultMapping: switch (union.discriminatorDefaultMapping) {
        final target? => rename(target),
        null => null,
      },
    );
  }

  /// Whether [schema] has the union [name] among its `allOf` members, at any
  /// depth.
  static bool _extends(SchemaObject schema, String name) =>
      schema is AllOfSchema &&
      schema.schemas.any(
        (member) =>
            member.name == name ||
            (isCyclicRef(member) && cyclicRefTargetName(member) == name) ||
            _extends(member, name),
      );

  /// The `allOf` members of [variant] composed with [shared]. The type of the
  /// keys their patterns add, if new, is named after [composed], if given.
  List<SchemaObject> _compose(
    SchemaObject variant,
    List<SchemaObject> shared,
    String pointer, [
    String? composed,
  ]) {
    // An untyped branch adds no member.
    final members = [if (!isUntypedSchema(variant)) variant, ...shared];
    final count = members.length;
    _combinePatterns(members, pointer);
    if (composed != null && members.length > count) {
      members[0] = _nameMembers(members[0], composed);
    }
    return members;
  }

  /// Whether composing the union branch [variant] with the [shared] keywords
  /// would change nothing in its class: the same properties, types,
  /// requiredness, flags, defaults and undeclared keys. The type of the
  /// discriminator property does not count: a variant often narrows it.
  bool _addsNothing(
    SchemaObject variant,
    List<SchemaObject> shared,
    String? discriminator,
    String pointer,
  ) {
    if (isCyclicRef(variant)) return false;
    final own = flattenAllOf(AllOfSchema(schemas: [variant]));
    final extra = flattenAllOf(AllOfSchema(schemas: shared));
    final composed = flattenAllOf(
      AllOfSchema(schemas: _compose(variant, shared, pointer)),
    );
    String type(SchemaObject schema) => jsonEncode(_typeKey(schema));
    String extraKeys(FlattenedAllOf flat) => switch (flat
        .additionalProperties) {
      final SchemaObject value =>
        '${type(value)} ${isNullableThroughAliases(value)}',
      true => 'open',
      null when flat.properties.isEmpty => 'open',
      _ => 'closed',
    };
    return composed.properties.values.every((property) {
          final name = property.specName;
          final mine = own.properties[name];
          final theirs = extra.properties[name];
          return mine != null &&
              mine.isReadOnly == property.isReadOnly &&
              mine.isWriteOnly == property.isWriteOnly &&
              own.required.contains(name) == composed.required.contains(name) &&
              const ['default', 'nullDefault'].every(
                (key) =>
                    jsonEncode(mine.constraints[key]) ==
                    jsonEncode(property.constraints[key]),
              ) &&
              (theirs == null ||
                  name == discriminator ||
                  type(mine.schema) == type(theirs.schema));
        }) &&
        extraKeys(own) == extraKeys(composed);
  }

  static String _notMerged(String subject) =>
      '$subject is not an object, so the keywords beside the union are not '
      'part of it.';

  /// Parses a `oneOf` or `anyOf` ([keyword]) schema.
  ///
  /// `anyOf` means "valid against at least one branch". A client decoding a
  /// payload only needs one matching shape, so an `anyOf` is generated
  /// exactly like a `oneOf`: a sealed class whose `fromJson` dispatches on a
  /// `discriminator`, when one is declared, and otherwise tries the branches
  /// by descending required and then declared property counts. Ties,
  /// including overlapping scalar branches, follow spec order. The first
  /// branch that decodes wins.
  ///
  /// `{type: 'null'}` branches are not variants: they make the result
  /// nullable. That covers the OpenAPI 3.1 spelling of an optional reference,
  /// `anyOf: [{$ref: Foo}, {type: 'null'}]` (what Pydantic and FastAPI emit
  /// for `Foo | None`), which becomes a nullable `Foo` rather than a union.
  SchemaObject _parseUnion(
    Map<String, dynamic> raw,
    String pointer,
    String? name,
    String keyword,
  ) {
    final branches = raw[keyword];
    if (branches is! List || branches.isEmpty) {
      throw OpenApiParseException(
        '"$keyword" must be a non-empty list of schemas.',
        jsonPointer: '$pointer/$keyword',
        sourceSpan: _sourceMap.spanAt('$pointer/$keyword'),
      );
    }
    if (keyword == 'anyOf' && raw.containsKey('oneOf')) {
      warnings.add(
        '${_describe(name, pointer)} has both "anyOf" and "oneOf": "oneOf" '
        'is not part of the generated code.',
      );
    }
    final hasData =
        _addsFields(raw) || raw.containsKey('allOf') || raw[r'$ref'] is String;
    // Branches that only constrain what is beside them add no data.
    if (hasData && branches.every(_onlyConstrains)) {
      return _parseKeywords(
        {...raw}
          ..remove('anyOf')
          ..remove('oneOf')
          ..remove('discriminator'),
        pointer,
        name,
        inherit: false,
        isParameter: false,
      );
    }
    final type = raw['type'];
    if (type is List) _normalizeTypeArray(type, raw, pointer);
    final parsed = _parseBranches(branches, '$pointer/$keyword');
    final all = [for (final v in parsed) v ?? const NullSchema()];
    if (parsed.every((v) => v == null)) {
      throw OpenApiParseException(
        'Every "$keyword" branch is the boolean schema `false`: no value is '
        'valid.',
        jsonPointer: '$pointer/$keyword',
        sourceSpan: _sourceMap.spanAt('$pointer/$keyword'),
      );
    }
    if (type == 'null' ||
        (type is List && type.isNotEmpty && type.every((t) => t == 'null'))) {
      if (parsed.nonNulls.any(
        (v) =>
            aliasTarget(v) is NullSchema ||
            isNullableThroughAliases(v) ||
            isUntypedSchema(v) ||
            unionAdmitsNull(v),
      )) {
        return NullSchema(
          name: name,
          description: raw['description'] as String?,
        );
      }
      throw OpenApiParseException(
        'The "type" beside "$keyword" only allows null, which every branch excludes: no value is valid.',
        jsonPointer: pointer,
        sourceSpan: _sourceMap.spanAt(pointer),
      );
    }
    // Index of each kept branch in the spec, for diagnostics.
    final sourceIndices = [
      for (var i = 0; i < all.length; i++)
        if (aliasTarget(all[i]) is! NullSchema) i,
    ];
    final variants = [for (final i in sourceIndices) all[i]];
    final hasNullBranch =
        variants.length != parsed.where((v) => v != null).length;
    // `null` is valid when any branch accepts it: a `{type: 'null'}` branch,
    // `nullable: true` on the anyOf, or a branch that is nullable itself
    // (`{type: [string, 'null']}`, `{nullable: true}`, a nullable `$ref`) —
    // unless a `type` next to the anyOf rules it out (`type: object`).
    final isNullable =
        raw['nullable'] == true ||
        // A nullable `$ref` beside the branches counts when all of them agree.
        (extendsRef(raw) && _admitsNull(raw, pointer, {}) == true) ||
        (_siblingTypeAllowsNull(raw) &&
            (hasNullBranch || variants.any(isNullableThroughAliases)));

    if (variants.isEmpty) {
      // Only null is valid, unless a `type` beside the
      // union rules null out too, and then nothing is.
      if (!isNullable) {
        throw OpenApiParseException(
          '"$keyword" only allows null, which the "type" beside it excludes: no '
          'value is valid.',
          jsonPointer: pointer,
          sourceSpan: _sourceMap.spanAt(pointer),
        );
      }
      return NullSchema(name: name, description: raw['description'] as String?);
    }

    return _buildUnion(
      raw,
      pointer,
      name,
      variants,
      keyword: keyword,
      isNullable: isNullable,
      sourceIndices: sourceIndices,
      shared: _parseShared(raw, pointer, name),
    );
  }

  /// Whether the union branch [branch] declares no data of its own, only
  /// constraints such as `required`.
  static bool _onlyConstrains(Object? branch) =>
      branch is Map &&
      (branch['type'] == null || branch['type'] == 'object') &&
      !const [
        r'$ref',
        'properties',
        'additionalProperties',
        'patternProperties',
        'items',
        'prefixItems',
        'enum',
        'const',
        'format',
        'allOf',
        'anyOf',
        'oneOf',
      ].any(branch.containsKey);

  /// Whether the object keywords of [raw] declare data.
  bool _addsFields(Map<String, dynamic> raw) {
    final properties = raw['properties'];
    return (properties is Map && properties.isNotEmpty) ||
        raw['additionalProperties'] is Map ||
        _patternsOf(raw) != null;
  }

  /// The object keywords of [raw], declared beside a composition.
  ObjectSchema _parseSibling(Map<String, dynamic> raw, String pointer) =>
      _parseObject(
        {
          for (final key in const [
            'properties',
            'required',
            'additionalProperties',
            'patternProperties',
          ])
            if (raw.containsKey(key)) key: raw[key],
        },
        pointer,
        null,
        false,
      );

  static String _describe(String? name, String pointer) =>
      name == null ? 'The schema at "$pointer"' : 'Schema "$name"';

  /// What the union [raw] declares beside its branches, as `allOf` members.
  List<SchemaObject> _parseShared(
    Map<String, dynamic> raw,
    String pointer,
    String? name,
  ) {
    final required = raw['required'];
    final shared = <SchemaObject>[
      if (_addsFields(raw) ||
          raw['additionalProperties'] == true ||
          (required is List && required.isNotEmpty))
        _parseSibling(raw, pointer),
    ];
    for (final (member, memberPointer) in _members(raw, pointer)) {
      final schema = _parse(
        schemaMap(member, memberPointer),
        memberPointer,
        null,
        inherit: true,
      );
      if (isUntypedSchema(schema)) continue;
      if (isCyclicRef(schema) || _isObjectLike(schema)) {
        shared.add(schema);
      } else {
        warnings.add(
          '${_describe(name, pointer)}: the "allOf" member at "$memberPointer" '
          'is not an object, so it is not part of the generated variants.',
        );
      }
    }
    return shared;
  }

  /// Whether [schema] is an object, so that it can be composed with others.
  static bool _isObjectLike(SchemaObject schema) => switch (aliasTarget(
    schema,
  )) {
    ObjectSchema() || AnySchema() => true,
    final AllOfSchema composition =>
      isUntypedSchema(composition) || _hasObjectMember(composition),
    _ => false,
  };

  /// Whether the `type` next to a composition keyword lets `null` through:
  /// true when there is none, or when it is `'null'` or a type array that
  /// lists `'null'`. A value must match both the `type` and the composition.
  bool _siblingTypeAllowsNull(Map<String, dynamic> raw) =>
      switch (raw['type']) {
        null => true,
        final List<dynamic> types => types.contains('null'),
        final type => type == 'null',
      };

  /// The branches of a union; `null` for a `false` one, which never matches.
  List<SchemaObject?> _parseBranches(List<dynamic> branches, String pointer) {
    return [
      for (var i = 0; i < branches.length; i++)
        if (_refResolver.isNever(branches[i], '$pointer/$i'))
          null
        else
          _parse(schemaMap(branches[i], '$pointer/$i'), '$pointer/$i', null),
    ];
  }

  /// Builds the [OneOfSchema] for a `oneOf` or `anyOf` ([keyword]) whose
  /// branches are [variants].
  SchemaObject _buildUnion(
    Map<String, dynamic> raw,
    String pointer,
    String? name,
    List<SchemaObject> variants, {
    required String keyword,
    required bool isNullable,
    required List<int> sourceIndices,
    required List<SchemaObject> shared,
  }) {
    // A single-branch union in an inline position (a parameter, a body) is
    // just that branch with extra ceremony: collapse it instead of generating
    // a sealed wrapper with one case. Named schemas are left alone —
    // collapsing '#/components/schemas/Foo: {oneOf: [Bar]}' would make Foo
    // disappear — except a nullable `$ref`, which is the OpenAPI 3.1 spelling
    // of the 3.0 idiom `Foo: {allOf: [{$ref: Bar}], nullable: true}` and is
    // generated the same way (see [_parseAllOf]).
    //
    // The wrapper's nullability survives the collapse (see [_collapseBranch]),
    // and so does its `description`, when the branch is inline and has none
    // of its own, so the documentation the spec author wrote on the wrapper
    // still reaches the generated code. A `$ref` branch IS the shared
    // component instance and keeps the component's own description; a branch
    // with a description of its own keeps it, as the more specific text.
    if (variants.length == 1 &&
        raw['discriminator'] == null &&
        (name == null || (isNullable && variants.single.name != null))) {
      final branch = variants.single;
      if (shared.isNotEmpty) {
        if (!isCyclicRef(branch) && !_isObjectLike(branch)) {
          warnings.add(_notMerged(_describe(name, pointer)));
        } else if (!_addsNothing(branch, shared, null, pointer)) {
          return AllOfSchema(
            name: name,
            description: _descriptionOf(raw, name),
            schemas: _compose(branch, shared, pointer),
            isNullable: isNullable,
          );
        }
      }
      return _collapseBranch(
        variants.single,
        raw['description'] as String?,
        isNullable,
      );
    }

    // `int | float`: a union of `integer` and `number` branches is a `num`,
    // whichever keyword spells it. Dart has the union built in, so it needs no
    // sealed wrapper (see [numericPrimitiveType]).
    // A sibling `type: integer` leaves only integers, whatever the branches.
    final type = raw['type'];
    final integerOnly =
        type == 'integer' ||
        (type is List && type.contains('integer') && !type.contains('number'));
    if (raw['discriminator'] == null &&
        _isIntegerOrNumber(variants, integerOnly: integerOnly)) {
      if (shared.isNotEmpty) {
        warnings.add(_notMerged(_describe(name, pointer)));
      }
      return PrimitiveSchema(
        name: name,
        description: raw['description'] as String?,
        primitiveType: integerOnly ? 'integer' : numericPrimitiveType,
        isNullable: isNullable,
      );
    }

    // Discriminator (optional)
    final discriminatorMap = raw['discriminator'] as Map?;
    String? discriminatorPropertyName;
    Map<String, String>? discriminatorMapping;
    String? discriminatorDefaultMapping;

    if (discriminatorMap != null) {
      discriminatorPropertyName = discriminatorMap['propertyName'] as String?;
      if (discriminatorPropertyName == null) {
        throw OpenApiParseException(
          '"discriminator" object is missing required "propertyName" field.',
          jsonPointer: '$pointer/discriminator',
          sourceSpan: _sourceMap.spanAt('$pointer/discriminator'),
        );
      }
      final rawMapping = discriminatorMap['mapping'] as Map?;
      if (rawMapping != null) {
        discriminatorMapping = {
          for (final MapEntry(:key, :value) in rawMapping.entries)
            // The branch of a `false` schema is dropped, and so is its value.
            if (!'$value'.startsWith('#') ||
                !_refResolver.isNever({
                  r'$ref': '$value',
                }, '$pointer/discriminator/mapping/$key'))
              key.toString():
                  _refResolver.pointerTargetName(
                    value.toString(),
                    '$pointer/discriminator/mapping/$key',
                  ) ??
                  value.toString(),
        };
      }

      // Validate discriminator: every resolved variant must have the property
      // Run AFTER resolution (variants list is now resolved) — Pitfall 7
      if (!shared.any(
        (s) => _hasDiscriminatorProperty(s, discriminatorPropertyName!),
      )) {
        _validateDiscriminator(
          variants,
          discriminatorPropertyName,
          pointer,
          keyword,
          sourceIndices,
        );
      }

      final rawDefault = discriminatorMap['defaultMapping'];
      if (rawDefault is String) {
        // A reference names the schema it resolves to, which is how the
        // variants are named: an alias takes the name of its target.
        discriminatorDefaultMapping =
            rawDefault.startsWith('#')
                ? _refResolver
                        .resolve(rawDefault, '$pointer/discriminator')
                        .name ??
                    rawDefault.split('/').last
                : _refResolver.pointerTargetName(
                      rawDefault,
                      '$pointer/discriminator/defaultMapping',
                    ) ??
                    rawDefault.split('/').last;
        if (!variants.any((v) => v.name == discriminatorDefaultMapping)) {
          throw OpenApiParseException(
            '"discriminator.defaultMapping" names "$rawDefault", which is not '
            'one of the oneOf variants. Point it at a variant or remove it.',
            jsonPointer: '$pointer/discriminator/defaultMapping',
            sourceSpan: _sourceMap.spanAt(
              '$pointer/discriminator/defaultMapping',
            ),
          );
        }
      }
    }

    return OneOfSchema(
      shared: shared,
      name: name,
      description: _descriptionOf(raw, name),
      isNullable: isNullable,
      isAnyOf: keyword == 'anyOf',
      sourceIndices: sourceIndices,
      variants: variants,
      discriminatorPropertyName: discriminatorPropertyName,
      discriminatorMapping: discriminatorMapping,
      discriminatorDefaultMapping: discriminatorDefaultMapping,
    );
  }

  /// Validation keywords documented on a generated field, in the order the
  /// spec lists them. See [SchemaProperty.constraints].
  static const _constraintKeywords = {
    'minimum',
    'maximum',
    'const',
    'exclusiveMinimum',
    'exclusiveMaximum',
    'multipleOf',
    'minLength',
    'maxLength',
    'pattern',
    'minItems',
    'maxItems',
    'uniqueItems',
    'minProperties',
    'maxProperties',
  };

  Map<String, Object> _constraintsOf(Object? rawSchema) {
    if (rawSchema is! Map) return const {};
    final tuple = _tupleOf(rawSchema);
    return {
      for (final e in rawSchema.entries)
        if (_constraintKeywords.contains(e.key) &&
            (e.value != null || e.key == 'const'))
          e.key as String: e.value ?? 'null',
      if (tuple != null) 'prefixItems': _describePositions(tuple),
    };
  }

  /// Whether [variants] are primitives that are each an `integer`, a
  /// `number`, or already both ([numericPrimitiveType]), covering both
  /// `integer` and `number` between them.
  ///
  /// A decimal branch keeps the union apart, unless [integerOnly] rules its
  /// fractional values out.
  bool _isIntegerOrNumber(
    List<SchemaObject> variants, {
    bool integerOnly = false,
  }) {
    const numeric = {'integer', 'number', numericPrimitiveType};
    final types = <String>{};
    for (final v in variants) {
      if (v is! PrimitiveSchema || !numeric.contains(v.primitiveType)) {
        return false;
      }
      // Decimal is not a subtype of num. With the opt-out a number
      // still decodes as a double, so the numeric shortcut applies.
      if (!integerOnly &&
          v.primitiveType == 'number' &&
          v.format == 'decimal' &&
          decimalType == DecimalType.decimal) {
        return false;
      }
      types.add(v.primitiveType);
    }
    return types.contains(numericPrimitiveType) ||
        _numericTypeOf(types.toList()) != null;
  }

  /// The schema a single-branch union collapses to: [branch], carrying the
  /// union's [description] and [nullable] flag.
  ///
  /// A named [branch] (a `$ref`) is the instance shared by every reference to
  /// that component and is never changed: a nullable one is wrapped the same
  /// way as the OpenAPI 3.0 idiom `{allOf: [{$ref}], nullable: true}` (see
  /// [_parseAllOf]), and [description] is dropped in favor of the component's
  /// own. An inline [branch] is rebuilt with the [description] (unless it
  /// declares one of its own) and nullability [nullable], which already weighs
  /// the one of [branch] (see [_parseUnion]).
  SchemaObject _collapseBranch(
    SchemaObject branch,
    String? description,
    bool nullable,
  ) {
    if (branch.name != null) {
      if (!nullable && branch.isNullable) {
        return _rebuild(
          branch,
          description: branch.description,
          isNullable: false,
        );
      }
      if (!nullable || branch.isNullable) return branch;
      return AllOfSchema(
        name: branch.name,
        description: description,
        schemas: [branch],
        isNullable: true,
      );
    }
    return _rebuild(
      branch,
      description: branch.description ?? description,
      isNullable: nullable,
    );
  }

  /// [schema] accepting `null`: a copy, unless it already does.
  SchemaObject asNullable(SchemaObject schema) =>
      _rebuild(schema, description: schema.description, isNullable: true);

  /// Copy a schema without mutating shared component instances.
  SchemaObject _rebuild(
    SchemaObject schema, {
    required String? description,
    required bool isNullable,
    String? name,
  }) {
    name ??= schema.name;
    if (name == schema.name &&
        description == schema.description &&
        isNullable == schema.isNullable) {
      return schema;
    }
    return switch (schema) {
      ObjectSchema() => ObjectSchema(
        name: name,
        description: description,
        isNullable: isNullable,
        properties: schema.properties,
        required: schema.required,
        additionalProperties: schema.additionalProperties,
        hasOpenPatterns: schema.hasOpenPatterns,
      ),
      EnumSchema() => EnumSchema(
        name: name,
        description: description,
        isNullable: isNullable,
        enumType: schema.enumType,
        values: schema.values,
      ),
      PrimitiveSchema() => PrimitiveSchema(
        name: name,
        description: description,
        isNullable: isNullable,
        primitiveType: schema.primitiveType,
        format: schema.format,
        contentMediaType: schema.contentMediaType,
        contentEncoding: schema.contentEncoding,
      ),
      ArraySchema() => ArraySchema(
        name: name,
        description: description,
        isNullable: isNullable,
        items: schema.items,
      ),
      AllOfSchema() => AllOfSchema(
        name: name,
        isParameterModel: schema.isParameterModel,
        description: description,
        isNullable: isNullable,
        schemas: schema.schemas,
      ),
      OneOfSchema() => OneOfSchema(
        shared: schema.shared,
        implicitNames: schema.implicitNames,
        name: name,
        description: description,
        isNullable: isNullable,
        isAnyOf: schema.isAnyOf,
        sourceIndices: schema.sourceIndices,
        variants: schema.variants,
        discriminatorPropertyName: schema.discriminatorPropertyName,
        discriminatorMapping: schema.discriminatorMapping,
        discriminatorDefaultMapping: schema.discriminatorDefaultMapping,
      ),
      NullSchema() => NullSchema(name: name, description: description),
      AnySchema() => AnySchema(name: name, description: description),
      _ => cyclicRefWithNullability(schema, isNullable),
    };
  }

  /// Validates that [discriminatorProperty] exists on every resolved variant.
  ///
  /// Must be called AFTER $ref resolution — checking pre-resolution maps produces
  /// false positives (Pitfall 7).
  void _validateDiscriminator(
    List<SchemaObject> variants,
    String discriminatorProperty,
    String pointer,
    String keyword,
    List<int> sourceIndices,
  ) {
    for (var v = 0; v < variants.length; v++) {
      final variant = variants[v];
      // The branch's index in the spec: the null branches were
      // dropped from [variants].
      final i = sourceIndices[v];
      if (!_hasDiscriminatorProperty(variant, discriminatorProperty)) {
        throw OpenApiParseException(
          '$keyword variant at index $i is missing the discriminator property '
          '"$discriminatorProperty". Every variant must declare this property.',
          jsonPointer: '$pointer/$keyword/$i',
          sourceSpan: _sourceMap.spanAt('$pointer/$keyword/$i'),
        );
      }
    }
  }

  /// Returns `true` if [schema] declares [property] directly or transitively
  /// through nested `allOf` members (recursive).
  bool _hasDiscriminatorProperty(SchemaObject schema, String property) {
    return switch (schema) {
      ObjectSchema() => schema.properties.any((p) => p.specName == property),
      AllOfSchema() => schema.schemas.any(
        (s) => _hasDiscriminatorProperty(s, property),
      ),
      OneOfSchema() => schema.shared.any(
        (s) => _hasDiscriminatorProperty(s, property),
      ),
      _ => false,
    };
  }

  /// Whether a schema of [type] admits `null`: it has no type constraint, or
  /// the type allows null (`type: [T, 'null']`, `nullable: true`, `'null'`).
  bool _typeAllowsNull(String? type, {required bool isNullable}) =>
      type == null || type == 'null' || isNullable;

  EnumSchema _parseEnum(
    Map<String, dynamic> raw,
    String pointer,
    String? name,
    String? declaredType,
    bool isNullable, {
    bool excludesNull = false,
  }) {
    final all = (raw['enum'] as List? ?? []).cast<dynamic>();
    // `null` is the absence of a value, not a constant: it makes the enum
    // nullable instead.
    final present = all.where((v) => v != null).toList();
    final inferred = _inferEnumType(present, pointer);
    final enumType =
        declaredType == numericPrimitiveType
            ? 'number'
            : declaredType ?? inferred ?? 'string';
    // `1.0` is the integer 1 on the wire of an integer enum: keep one literal
    // (`1`), not the double's text.
    final values =
        enumType == 'integer'
            ? [
              for (final v in present)
                v is double && v == v.truncate() ? v.toInt() : v,
            ]
            : present;
    return EnumSchema(
      name: name,
      description: _descriptionOf(raw, name),
      enumType: enumType,
      values: values,
      isNullable:
          isNullable ||
          (values.length != all.length &&
              !excludesNull &&
              _typeAllowsNull(declaredType, isNullable: isNullable)),
    );
  }

  /// The primitive type shared by [values], or null when there are none.
  /// Throws when they do not share one.
  String? _inferEnumType(List<dynamic> values, String pointer) {
    final types = {
      for (final v in values)
        switch (v) {
          int() => 'integer',
          num() => 'number',
          bool() => 'boolean',
          String() => 'string',
          _ => v.runtimeType.toString(),
        },
    };
    if (types.length > 1 && types.difference({'integer', 'number'}).isEmpty) {
      return 'number';
    }
    if (types.length > 1) {
      throw OpenApiParseException(
        'Enum mixes value types (${(types.toList()..sort()).join(', ')}): '
        'a generated enum has a single wire type. Split it into one enum per '
        'type or use "oneOf".',
        jsonPointer: '$pointer/enum',
        sourceSpan: _sourceMap.spanAt('$pointer/enum'),
      );
    }
    return types.isEmpty ? null : types.first;
  }

  ArraySchema _parseArray(
    Map<String, dynamic> raw,
    String pointer,
    String? name,
    bool isNullable,
  ) {
    final itemsRaw = raw['items'];
    if (itemsRaw is! Map &&
        itemsRaw is! bool &&
        specVersion.startsWith('3.0')) {
      throw OpenApiParseException(
        'Array schema is missing required "items" field.',
        jsonPointer: '$pointer/items',
        sourceSpan: _sourceMap.spanAt('$pointer/items'),
      );
    }
    // From 3.1 `items` can be omitted or a boolean, but nothing else.
    if (raw.containsKey('items') && itemsRaw is! Map && itemsRaw is! bool) {
      throw OpenApiParseException(
        'Array "items" must be a schema.',
        jsonPointer: '$pointer/items',
        sourceSpan: _sourceMap.spanAt('$pointer/items'),
      );
    }
    // `prefixItems` (3.1+) describes a tuple. Dart has no type for it, so it
    // is a list of the type every element shares, or of `Object?`.
    final tuple = _tupleOf(raw);
    final (itemSchema, itemPointer) =
        tuple == null
            ? (itemsRaw, '$pointer/items')
            : _commonElement(raw, tuple, pointer) ?? (null, '$pointer/items');
    final items =
        itemSchema is Map && !_refResolver.isNever(itemSchema, itemPointer)
            ? _parse(Map<String, dynamic>.from(itemSchema), itemPointer, null)
            : const AnySchema();
    var description = _descriptionOf(raw, name);
    if (tuple != null) {
      description = [
        if (description != null) description,
        'Tuple positions: ${_describePositions(tuple)}.',
      ].join('\n\n');
    }
    return ArraySchema(
      name: name,
      description: description,
      items: items,
      isNullable: isNullable,
    );
  }

  /// The `prefixItems` of the array [raw], or `null` when it is not a tuple.
  /// OpenAPI 3.0 has no such keyword.
  List<dynamic>? _tupleOf(Map<dynamic, dynamic> raw) {
    final tuple = raw['prefixItems'];
    return tuple is List && !specVersion.startsWith('3.0') ? tuple : null;
  }

  /// The common element schema of the [tuple] array [raw] and its pointer,
  /// or `null` when the element shapes differ.
  ///
  /// `items` describes the elements after the positions. There are none with
  /// `items: false`, or when `maxItems` allows no more than the positions;
  /// without `items` they can be anything. The result is `items` itself where
  /// it has the shared shape, so a schema typed by `items` alone does not
  /// change with what the comparison ignores.
  (Object?, String)? _commonElement(
    Map<dynamic, dynamic> raw,
    List<dynamic> tuple,
    String pointer,
  ) {
    final maxItems = raw['maxItems'];
    final closed =
        raw['items'] == false || (maxItems is num && maxItems <= tuple.length);
    // Positions beyond `maxItems` never hold an element.
    final elements = [
      ...tuple.take(
        maxItems is num && maxItems >= 1 ? maxItems.toInt() : tuple.length,
      ),
      if (!closed) raw['items'],
    ];
    final shapes = {for (final element in elements) _shapeOf(element, pointer)};
    // `prefixItems` alone also allows non-arrays, yet on its own such a schema
    // is read as an object, which would fail to decode an array element.
    if (shapes.length != 1 || elements.any(_isUntypedTuple)) return null;
    final items = raw['items'];
    return items is Map && shapes.contains(_shapeOf(items, pointer))
        ? (items, '$pointer/items')
        : (elements.first, '$pointer/prefixItems/0');
  }

  static bool _isUntypedTuple(Object? schema) =>
      schema is Map &&
      schema.containsKey('prefixItems') &&
      !const [
        'type',
        'items',
        r'$ref',
        'properties',
        'additionalProperties',
      ].any(schema.containsKey);

  /// The `format` values that pick the Dart type of a schema.
  static const _typedFormats = {
    'date-time',
    'date',
    'uri',
    'uri-reference',
    'uuid',
    'decimal',
    base64Format,
  };

  /// The `format` of a primitive: a string with a base64 `contentEncoding` is
  /// one of bytes, except a `format: binary` one.
  static String? _formatOf(Map<dynamic, dynamic> raw, String type) {
    final format = raw['format'] as String?;
    if (type != 'string' || format == 'binary') return format;
    return switch ('${raw['contentEncoding']}'.toLowerCase()) {
      'base64url' => base64UrlFormat,
      'base64' => base64Format,
      _ => format,
    };
  }

  /// Keywords that never change the Dart type of a schema.
  static const _annotationKeywords = {
    'title',
    'description',
    'default',
    'example',
    'examples',
    'deprecated',
    r'$comment',
    'readOnly',
    'writeOnly',
    'externalDocs',
    'xml',
    'minimum',
    'maximum',
    'exclusiveMinimum',
    'exclusiveMaximum',
    'multipleOf',
    'minLength',
    'maxLength',
    'pattern',
    'minItems',
    'uniqueItems',
    'minProperties',
    'maxProperties',
  };

  /// A comparable form of [schema] and of its subschemas without what leaves
  /// their Dart type alone.
  ///
  /// `const` only types a schema with no `type`, and counts there as the type
  /// of its value. A tuple counts as the list of its common element.
  /// [pointer] identifies the document that owns the schema and its inline
  /// subschemas.
  String _shapeOf(Object? schema, String pointer) {
    if (schema == true) return _shapeOf(const <String, Object>{}, pointer);
    if (schema is! Map) return jsonEncode(schema);
    final entries = {
      for (final MapEntry(:key, :value) in schema.entries)
        if (!_annotationKeywords.contains(key) && !'$key'.startsWith('x-'))
          '$key': value,
    };
    if (entries[r'$ref'] case final String ref) {
      entries[r'$ref'] = _refResolver.referenceForComparison(ref, pointer);
    }
    if (entries['discriminator'] case final Map discriminator
        when entries['oneOf'] is List || entries['anyOf'] is List) {
      final normalized = _refResolver.discriminatorForComparison(
        discriminator,
        '$pointer/discriminator',
      );
      // JSON encoding preserves map insertion order.
      if (normalized['mapping'] case final Map mapping) {
        normalized['mapping'] = SplayTreeMap<String, Object?>.from(mapping);
      }
      entries['discriminator'] = SplayTreeMap<String, Object?>.from(normalized);
    }
    // Only what is parsed as an array is compared as a tuple.
    final isArray = switch (entries['type']) {
      null => entries.containsKey('items'),
      final List<dynamic> types => types.contains('array'),
      final type => type == 'array',
    };
    final tuple = isArray ? _tupleOf(schema) : null;
    if (tuple != null) {
      entries
        ..remove('prefixItems')
        ..['items'] =
            _commonElement(schema, tuple, pointer)?.$1 ??
            const <String, Object>{};
    }
    entries.remove('maxItems');
    if (!_typedFormats.contains(entries['format'])) entries.remove('format');
    for (final key in ['items', 'additionalProperties']) {
      if (entries[key] is Map) entries[key] = _shapeOf(entries[key], pointer);
    }
    for (final key in ['oneOf', 'anyOf', 'allOf']) {
      if (entries[key] case final List<dynamic> schemas) {
        entries[key] =
            schemas.map((schema) => _shapeOf(schema, pointer)).toList();
      }
    }
    for (final key in ['properties', 'patternProperties']) {
      if (entries[key] case final Map<dynamic, dynamic> schemas) {
        final names = schemas.keys.map((name) => '$name').toList()..sort();
        entries[key] = [
          for (final name in names) [name, _shapeOf(schemas[name], pointer)],
        ];
      }
    }
    final constType = switch (entries['const']) {
      bool() => 'boolean',
      int() => 'integer',
      num() => 'number',
      String() => 'string',
      _ => null,
    };
    if (entries.containsKey('type')) {
      entries.remove('const');
    } else if (constType != null) {
      entries
        ..remove('const')
        ..['type'] = constType;
    }
    final keys = entries.keys.toList()..sort();
    return jsonEncode(
      [
        for (final key in keys) [key, entries[key]],
      ],
      toEncodable: (reference) {
        final (target, raw) = reference as (String?, String?);
        return [target, raw];
      },
    );
  }

  /// The types of the tuple positions, for documentation.
  static String _describePositions(List<dynamic> tuple) =>
      tuple.map(_describeType).join(', ');

  static String _describeType(Object? schema) {
    if (schema is! Map) return schema == false ? 'never' : 'any';
    final ref = schema[r'$ref'];
    if (ref is String) return ref.split('/').last;
    final union = schema['oneOf'] ?? schema['anyOf'];
    if (union is List) return union.map(_describeType).join(' | ');
    final type = schema['type'];
    if (type is List) return type.join(' | ');
    if (type is String) return type;
    if (schema.containsKey('enum')) return 'enum';
    if (schema.containsKey('properties')) return 'object';
    return 'any';
  }

  static String _encode(String segment) =>
      segment.replaceAll('~', '~0').replaceAll('/', '~1');

  ObjectSchema _parseObject(
    Map<String, dynamic> raw,
    String pointer,
    String? name,
    bool isNullable,
  ) {
    final rawProperties = raw['properties'] as Map?;
    final requiredList = (raw['required'] as List? ?? []).cast<String>();
    final properties = <SchemaProperty>[];

    if (rawProperties != null) {
      rawProperties.forEach((key, raw) {
        final propName = key.toString();
        final propPointer = '$pointer/properties/${_encode(propName)}';
        // A `false` property is never present.
        if (_refResolver.isNever(raw, propPointer)) {
          if (requiredList.contains(propName)) {
            throw OpenApiParseException(
              'Property "$propName" is required, but its schema is `false`, '
              'which no value matches.',
              jsonPointer: propPointer,
              sourceSpan: _sourceMap.spanAt(propPointer),
            );
          }
          return;
        }
        final value = schemaMap(raw, propPointer);
        final propSchema = _parse(value, propPointer, null);
        properties.add(
          SchemaProperty(
            specName: propName,
            schema: propSchema,
            description: _useSiteDescription(value),
            isRequired: requiredList.contains(propName),
            constraints: {
              ..._constraintsOf(value),
              if (_refResolver.defaultOf(value, propPointer)
                  case final fallback?)
                // An explicit null is kept apart: it hides the default an
                // `allOf` would inherit.
                if (fallback.value case final Object found)
                  'default': found
                else
                  'nullDefault': true,
              // The reason a referenced schema gives, when it gives one.
              if (_refResolver.declaresFlag(value, 'deprecated', propPointer))
                'deprecated':
                    _refResolver.deprecationReason(value, propPointer) ?? true,
            },
            isReadOnly: _refResolver.declaresFlag(
              value,
              'readOnly',
              propPointer,
            ),
            isWriteOnly: _refResolver.declaresFlag(
              value,
              'writeOnly',
              propPointer,
            ),
          ),
        );
      });
    }

    return ObjectSchema(
      name: name,
      description: _descriptionOf(raw, name),
      properties: properties,
      required: requiredList,
      additionalProperties: _parseExtras(raw, pointer),
      hasOpenPatterns:
          _patternsOf(raw) != null && raw['additionalProperties'] is! Map,
      isNullable: isNullable,
    );
  }

  /// The `patternProperties` of [raw], or `null` when it has none. OpenAPI 3.0
  /// has no such keyword.
  Map<dynamic, dynamic>? _patternsOf(Map<dynamic, dynamic> raw) {
    final patterns = raw['patternProperties'];
    return patterns is Map &&
            patterns.isNotEmpty &&
            !specVersion.startsWith('3.0')
        ? patterns
        : null;
  }

  /// What the undeclared keys of the object [raw] hold: a [SchemaObject], or
  /// the boolean `additionalProperties`, or `null` when nothing is said.
  ///
  /// The patterns are not enforced, so a key can hold what any of them, or a
  /// typed `additionalProperties`, describes. The keys no pattern matches are
  /// open to any value only when `additionalProperties: true` says so.
  Object? _parseExtras(Map<String, dynamic> raw, String pointer) {
    final additional = raw['additionalProperties'];
    final patterns = _patternsOf(raw);
    final sources = <(Object?, String)>[
      if (patterns != null)
        for (final MapEntry(:key, :value) in patterns.entries)
          (value, '$pointer/patternProperties/${_encode('$key')}'),
      if (additional is Map &&
          !_refResolver.isNever(additional, '$pointer/additionalProperties'))
        (additional, '$pointer/additionalProperties'),
    ];
    final values = <SchemaObject>[];
    var untyped = false;
    for (final (value, valuePointer) in sources) {
      switch (value) {
        // No value is valid for such a key.
        case false:
          break;
        case true:
          untyped = true;
        case Map():
          values.add(
            _parse(Map<String, dynamic>.from(value), valuePointer, null),
          );
        default:
          throw OpenApiParseException(
            'A "patternProperties" value must be a schema.',
            jsonPointer: valuePointer,
            sourceSpan: _sourceMap.spanAt(valuePointer),
          );
      }
    }
    if (additional == true) return true;
    if (untyped) return const AnySchema();
    if (values.isEmpty) {
      if (additional is bool) return additional;
      return additional is Map && sources.isEmpty ? false : null;
    }
    if (values.length == 1) return values.single;
    return _commonValue(values, '$pointer/patternProperties');
  }

  /// Gives the `allOf` members [schemas] one type for their undeclared keys
  /// when `patternProperties` type them: each member describes keys of its own,
  /// while a merged object only keeps the first type.
  ///
  /// A typed `additionalProperties` describes every undeclared key, so it wins
  /// over the patterns of the other members.
  void _combinePatterns(List<SchemaObject> schemas, String pointer) {
    final sources = [
      for (final schema in schemas)
        if (_extrasSource(schema) case final source?) source,
    ];
    if (sources.length < 2 || !sources.any((s) => s.hasOpenPatterns)) return;
    final typed = [
      for (final source in sources)
        if (source.additionalProperties case final SchemaObject value)
          (value: value, isOpen: source.hasOpenPatterns),
    ];
    final covering = typed.where((t) => !t.isOpen).firstOrNull;
    final SchemaObject common;
    if (covering != null) {
      common = covering.value;
    } else if (sources.any((s) => s.additionalProperties == true)) {
      common = const AnySchema();
    } else {
      common = _commonValue([for (final t in typed) t.value], '$pointer/allOf');
    }
    // The first type is already the right one, and is known to cover every key
    // or not: a composition this one is a member of depends on it.
    if (typed.isNotEmpty &&
        identical(common, typed.first.value) &&
        typed.first.isOpen == (covering == null)) {
      return;
    }
    for (final (i, schema) in schemas.indexed) {
      // Its own type is not used: no class must be made of it.
      if (schema is ObjectSchema && schema.name == null) {
        schemas[i] = ObjectSchema(
          description: schema.description,
          isNullable: schema.isNullable,
          properties: schema.properties,
          required: schema.required,
        );
      }
    }
    // The first type is the one the merged object keeps.
    schemas.insert(
      0,
      ObjectSchema(
        properties: const [],
        required: const [],
        additionalProperties: common,
        hasOpenPatterns: covering == null,
      ),
    );
  }

  /// The object that gives the `allOf` member [schema] the type of its
  /// undeclared keys: itself, or the one a nested `allOf` keeps.
  static ObjectSchema? _extrasSource(SchemaObject schema) {
    final seen = Set<AllOfSchema>.identity();
    Iterable<ObjectSchema> objects(SchemaObject member) => switch (member) {
      ObjectSchema() => [member],
      AllOfSchema() when seen.add(member) => member.schemas.expand(objects),
      OneOfSchema(:final shared) => shared.expand(objects),
      _ => const [],
    };
    final all = objects(schema).toList();
    return all
            .where((o) => o.additionalProperties is SchemaObject)
            .firstOrNull ??
        all.where((o) => o.additionalProperties == true).firstOrNull;
  }

  /// The schema of a map whose values are each described by one of [values]:
  /// the one they share, or else their union.
  SchemaObject _commonValue(List<SchemaObject> values, String pointer) {
    if (values.any(isUntypedSchema)) return const AnySchema();
    final byType = <String, SchemaObject>{};
    var isNullable = false;
    for (final schema in values) {
      if (aliasTarget(schema) is NullSchema) {
        isNullable = true;
        continue;
      }
      isNullable = isNullable || isNullableThroughAliases(schema);
      byType.update(
        jsonEncode(_typeKey(schema)),
        (known) => _sharedValue(known, schema),
        ifAbsent: () => schema,
      );
    }
    final variants = byType.values.toList();
    if (variants.isEmpty) return const NullSchema();
    if (variants.length == 1) {
      return _collapseBranch(variants.single, null, isNullable);
    }
    // A `decimal` is no `num`.
    if (_isIntegerOrNumber(variants) &&
        !variants.any(
          (v) => v is PrimitiveSchema && _typedFormats.contains(v.format),
        )) {
      return PrimitiveSchema(
        primitiveType: numericPrimitiveType,
        isNullable: isNullable,
      );
    }
    final union = OneOfSchema(
      isAnyOf: true,
      isNullable: isNullable,
      variants: variants,
    );
    _declaredAt[union] = pointer;
    return union;
  }

  /// The schema for the values of both [known] and [other], which have the same
  /// [_typeKey]: [known], with a plain `number` wherever [other] has one, since
  /// a `double` would round the large integers it keeps.
  ///
  /// With [namesEnums] an inline enum is kept, see [_typeKey].
  SchemaObject _sharedValue(
    SchemaObject known,
    SchemaObject other, {
    bool namesEnums = false,
  }) {
    if (known.name != null) return known;
    bool isDouble(SchemaObject schema) =>
        schema is PrimitiveSchema &&
        (schema.format == 'double' || schema.format == 'float');
    var changed = false;
    SchemaObject part(
      SchemaObject known,
      SchemaObject other, {
      required bool namesEnums,
    }) {
      final shared = _sharedValue(known, other, namesEnums: namesEnums);
      changed = changed || !identical(shared, known);
      return shared;
    }

    List<SchemaObject> parts(
      List<SchemaObject> known,
      List<SchemaObject> other,
    ) => [
      for (final (i, schema) in known.indexed)
        part(schema, other[i], namesEnums: true),
    ];

    final SchemaObject shared;
    switch ((known, other)) {
      case (EnumSchema(:final enumType), _) when !namesEnums:
        return PrimitiveSchema(
          primitiveType: enumType,
          isNullable: known.isNullable,
        );
      // [other] can be an inline enum of numbers, which keeps them as they are.
      case (PrimitiveSchema(:final primitiveType), _)
          when isDouble(known) && !isDouble(other):
        return PrimitiveSchema(
          primitiveType: primitiveType,
          isNullable: known.isNullable,
        );
      case (ArraySchema(:final items), final ArraySchema other):
        shared = ArraySchema(
          description: known.description,
          isNullable: known.isNullable,
          items: part(items, other.items, namesEnums: namesEnums),
        );
      case (final ObjectSchema known, final ObjectSchema other):
        shared = ObjectSchema(
          description: known.description,
          isNullable: known.isNullable,
          properties: [
            for (final (i, property) in known.properties.indexed)
              SchemaProperty(
                specName: property.specName,
                schema: part(
                  property.schema,
                  other.properties[i].schema,
                  namesEnums: true,
                ),
                isRequired: property.isRequired,
                constraints: property.constraints,
                isReadOnly: property.isReadOnly,
                isWriteOnly: property.isWriteOnly,
                description: property.description,
              ),
          ],
          required: known.required,
          additionalProperties: switch ((
            known.additionalProperties,
            other.additionalProperties,
          )) {
            (final SchemaObject known, final SchemaObject other) => part(
              known,
              other,
              namesEnums: false,
            ),
            (final extras, _) => extras,
          },
          hasOpenPatterns: known.hasOpenPatterns,
        );
      case (final AllOfSchema known, final AllOfSchema other):
        shared = AllOfSchema(
          isParameterModel: known.isParameterModel,
          description: known.description,
          isNullable: known.isNullable,
          schemas: parts(known.schemas, other.schemas),
        );
      case (final OneOfSchema known, final OneOfSchema other):
        shared = OneOfSchema(
          shared: known.shared,
          description: known.description,
          isNullable: known.isNullable,
          isAnyOf: known.isAnyOf,
          sourceIndices: known.sourceIndices,
          variants: parts(known.variants, other.variants),
          discriminatorPropertyName: known.discriminatorPropertyName,
          discriminatorMapping: known.discriminatorMapping,
          discriminatorDefaultMapping: known.discriminatorDefaultMapping,
        );
      default:
        return known;
    }
    if (!changed) return known;
    _declaredAt[shared] = _declaredAt[known];
    return shared;
  }

  /// The type of the map value [schema] as a JSON value, equal for the schemas
  /// of one Dart type, nullable or not. It is encoded once, as a whole: a key
  /// made of encoded keys would double in size at each level.
  ///
  /// An inline enum is its wire value in a map, whatever its constants. With
  /// [namesEnums] it gets a class of its own, so they are part of the key.
  static Object _typeKey(SchemaObject schema, {bool namesEnums = false}) {
    if (isCyclicRef(schema)) return ['model', cyclicRefTargetName(schema)];
    if (schema.name case final name?) return ['model', name];
    List<Object> member(SchemaObject part, {bool namesEnums = true}) => [
      _typeKey(part, namesEnums: namesEnums),
      isNullableThroughAliases(part),
    ];
    return switch (schema) {
      EnumSchema(:final enumType, :final values) =>
        namesEnums ? ['enum', enumType, values] : enumType,
      // Both alphabets are one Dart type.
      PrimitiveSchema(isBytes: true) => [schema.primitiveType, base64Format],
      PrimitiveSchema(:final primitiveType, :final format) =>
        _typedFormats.contains(format)
            ? [primitiveType, format]
            : primitiveType,
      ArraySchema(:final items) => [
        'array',
        member(items, namesEnums: namesEnums),
      ],
      AllOfSchema(:final schemas) => [
        'allOf',
        ...schemas.map((s) => member(s)),
      ],
      OneOfSchema(:final variants, :final discriminatorMapping) => [
        'oneOf',
        schema.discriminatorPropertyName,
        schema.discriminatorDefaultMapping,
        [
          for (final value
              in (discriminatorMapping?.keys.toList() ?? [])..sort())
            [value, discriminatorMapping![value]],
        ],
        ...variants.map((v) => member(v)),
        if (schema.shared.isNotEmpty) ['shared', ...schema.shared.map(member)],
      ],
      ObjectSchema(
        :final properties,
        :final required,
        additionalProperties: final extras,
      ) =>
        [
          'object',
          [
            for (final p in properties)
              [
                p.specName,
                member(p.schema),
                p.isReadOnly,
                p.isWriteOnly,
                '${p.constraints['default']}',
              ],
          ],
          [...required]..sort(),
          extras is SchemaObject ? member(extras, namesEnums: false) : extras,
        ],
      _ => '${schema.runtimeType}',
    };
  }

  /// Names the inline schemas that [schema], generated as the class [owner],
  /// contains (see [_nameInline]).
  SchemaObject _nameMembers(SchemaObject schema, String owner) {
    switch (schema) {
      case ObjectSchema(:final additionalProperties):
        return ObjectSchema(
          name: schema.name,
          description: schema.description,
          isNullable: schema.isNullable,
          required: schema.required,
          properties: [
            for (final property in schema.properties)
              _nameProperty(property, owner),
          ],
          additionalProperties:
              additionalProperties is SchemaObject
                  ? _nameInline(
                    additionalProperties,
                    owner,
                    position: '/additionalProperties',
                    suffix: 'Value',
                  )
                  : additionalProperties,
          hasOpenPatterns: schema.hasOpenPatterns,
        );
      case ArraySchema(:final items):
        return ArraySchema(
          name: schema.name,
          description: schema.description,
          isNullable: schema.isNullable,
          items: _nameInline(items, owner, position: '/items', suffix: 'Item'),
        );
      case AllOfSchema():
        return AllOfSchema(
          name: schema.name,
          isParameterModel: schema.isParameterModel,
          description: schema.description,
          isNullable: schema.isNullable,
          schemas: [
            for (final member in schema.schemas)
              // Only objects are merged in the class, along with their fields.
              member.name == null &&
                      (member is ObjectSchema || member is AllOfSchema)
                  ? _nameMembers(member, owner)
                  : member,
          ],
        );
      case OneOfSchema(:final variants):
        return OneOfSchema(
          shared: [
            for (final member in schema.shared)
              member.name == null ? _nameMembers(member, owner) : member,
          ],
          name: schema.name,
          description: schema.description,
          isNullable: schema.isNullable,
          isAnyOf: schema.isAnyOf,
          sourceIndices: schema.sourceIndices,
          variants: [
            for (final (i, variant) in variants.indexed)
              _nameVariant(variant, owner, i),
          ],
          discriminatorPropertyName: schema.discriminatorPropertyName,
          discriminatorMapping: schema.discriminatorMapping,
          discriminatorDefaultMapping: schema.discriminatorDefaultMapping,
        );
      default:
        return schema;
    }
  }

  /// Names the inline schemas of the branch [index] of the union [owner], and
  /// the branch itself when it is an object with properties, a composition or a
  /// union: the class of any other one is named by [OneOfPlan].
  SchemaObject _nameVariant(SchemaObject schema, String owner, int index) {
    final variant = _unwrapInline(schema, _isContainer);
    if (variant.name != null) return variant;
    return switch (variant) {
      ObjectSchema(properties: []) ||
      ArraySchema() => _nameMembers(variant, '${owner}Variant$index'),
      ObjectSchema() || OneOfSchema() => _hoist(
        variant,
        owner,
        'Variant$index',
        '/variants/$index',
      ),
      AllOfSchema() when _hasObjectMember(variant) => _hoist(
        variant,
        owner,
        'Variant$index',
        '/variants/$index',
      ),
      _ => variant,
    };
  }

  SchemaProperty _nameProperty(SchemaProperty property, String owner) {
    return SchemaProperty(
      specName: property.specName,
      schema: _nameInline(
        property.schema,
        owner,
        position: '/properties/${_encode(property.specName)}',
        suffix: toPascalCase(property.specName),
        enumSuffix: toPascalCase(property.specName),
      ),
      isRequired: property.isRequired,
      constraints: property.constraints,
      isReadOnly: property.isReadOnly,
      isWriteOnly: property.isWriteOnly,
      description: property.description,
    );
  }

  /// Gives the inline [schema] found at [position] in [owner] a class, named
  /// `<Owner><Suffix>`, when it is a union or an object with properties of its
  /// own, and registers it in [hoistedSchemas].
  ///
  /// Looks through arrays, whose items add `Item` to the name, and through
  /// maps, whose values add `Value`. An enum is named only where a property
  /// holds it, itself or as an array item: it is `<Owner><[enumSuffix]>`, and
  /// its wire value elsewhere. Named schemas are returned untouched: they are
  /// shared component instances, not inline declarations.
  SchemaObject _nameInline(
    SchemaObject schema,
    String owner, {
    required String position,
    required String suffix,
    String? enumSuffix,
  }) {
    final inline = _unwrapInline(schema, _isContainer);
    if (inline.name != null) return inline;
    switch (inline) {
      case EnumSchema():
        return enumSuffix == null
            ? inline
            : _hoist(inline, owner, enumSuffix, position);
      case OneOfSchema():
      case ObjectSchema(properties: [_, ...]):
        return _hoist(inline, owner, suffix, position);
      case AllOfSchema() when _hasObjectMember(inline):
        return _hoist(inline, owner, suffix, position);
      case ObjectSchema(additionalProperties: final SchemaObject value):
        return ObjectSchema(
          description: inline.description,
          isNullable: inline.isNullable,
          properties: const [],
          required: inline.required,
          hasOpenPatterns: inline.hasOpenPatterns,
          additionalProperties: _nameInline(
            value,
            owner,
            position: '$position/additionalProperties',
            suffix: '${suffix}Value',
          ),
        );
      case ArraySchema(:final items):
        return ArraySchema(
          description: inline.description,
          isNullable: inline.isNullable,
          items: _nameInline(
            items,
            owner,
            position: '$position/items',
            suffix: '${suffix}Item',
            enumSuffix: enumSuffix,
          ),
        );
      default:
        return inline;
    }
  }

  SchemaObject _hoist(
    SchemaObject schema,
    String owner,
    String suffix,
    String position,
  ) {
    final key = (owner, position);
    final target = _namingParameter ? null : _declaredAt[schema];
    final known =
        _hoistedByKey[key] ??
        // A `$ref` to this very position has already named it.
        (target == null ? null : _refResolver.schemaNamedAt(target));
    if (known != null && !isCyclicRef(known)) {
      // Members of an `allOf` that declare one property differently: this one
      // stays inline, and is reported when they are merged.
      if (known.runtimeType != schema.runtimeType ||
          declaresMore(schema, than: known)) {
        return schema;
      }
      // Parsed while one of its members was still being resolved: now that
      // the member is complete, so is the class.
      if (!_refersBack(known) || _refersBack(schema)) return known;
    } else if (known != null) {
      return cyclicRefWithNullability(known, schema.isNullable);
    }
    final name = known?.name ?? _claimName('${toPascalCase(owner)}$suffix');
    final named = _nameMembers(
      _rebuild(
        schema,
        name: name,
        description: schema.description,
        isNullable: schema.isNullable,
      ),
      name,
    );
    if (target != null) _refResolver.nameSchemaAt(target, named);
    _hoisted[name] = named;
    return _hoistedByKey[key] = named;
  }

  /// Whether [schema] holds a back-reference, itself or in the inline schemas
  /// it contains: a class made of it would miss the members of an `allOf` or
  /// the variant of a union, and not know what a field refers to.
  bool _refersBack(SchemaObject schema) {
    final seen = Set<SchemaObject>.identity();
    bool visit(SchemaObject part) {
      if (isCyclicRef(part)) return true;
      final name = part.name;
      // Another component is complete on its own. An alias of a
      // back-reference has the name of its target.
      if (name != null &&
          !identical(part, schema) &&
          !_hoisted.containsKey(name)) {
        return isCyclicRef(aliasTarget(part));
      }
      if (!seen.add(part)) return false;
      return switch (part) {
        ObjectSchema(:final properties, :final additionalProperties) =>
          properties.any((property) => visit(property.schema)) ||
              (additionalProperties is SchemaObject &&
                  visit(additionalProperties)),
        ArraySchema(:final items) => visit(items),
        AllOfSchema(:final schemas) => schemas.any(visit),
        OneOfSchema(:final variants) => variants.any(visit),
        _ => false,
      };
    }

    return visit(schema);
  }

  static bool _isContainer(SchemaObject schema) =>
      schema is OneOfSchema || schema is ObjectSchema || schema is ArraySchema;

  /// The inline union an inline `allOf` only wraps, which has a class where the
  /// `allOf` would have one with no fields; any other [schema] as it is.
  SchemaObject unwrapInlineUnion(SchemaObject schema) =>
      _unwrapInline(schema, (target) => target is OneOfSchema);

  /// The inline schema an inline `allOf` only wraps, when it passes [test]; any
  /// other [schema] as it is.
  SchemaObject _unwrapInline(
    SchemaObject schema,
    bool Function(SchemaObject target) test,
  ) {
    if (schema is! AllOfSchema || schema.name != null) return schema;
    final target = aliasTarget(schema);
    if (target.name != null || !test(target)) return schema;
    final unwrapped = _rebuild(
      target,
      description: schema.description ?? target.description,
      isNullable: isNullableThroughAliases(schema),
    );
    _declaredAt[unwrapped] = _declaredAt[schema];
    return unwrapped;
  }

  /// Parses the schema of the parameter [name] of [owner], an operation or a
  /// path. An inline `allOf` that composes an object gets a model of its own,
  /// `<Owner><Name>Parameter`; one of scalars or arrays keeps the type of its
  /// first member.
  ///
  /// Claims class names, so it must only be called for parameters in use.
  SchemaObject parseParameter(
    Map<String, dynamic> raw,
    String pointer,
    String owner,
    String name,
  ) {
    final schema = _parse(raw, pointer, null, isParameter: true);
    if (schema is! AllOfSchema ||
        schema.name != null ||
        schema.schemas.length < 2 ||
        !_hasObjectMember(schema)) {
      return schema;
    }
    // Inline fields are hoisted only now: a reference resolved while parsing
    // the members can have taken the preferred name.
    final model = allocateClassName('$owner${toPascalCase(name)}Parameter');
    _namingParameter = true;
    final named = AllOfSchema(
      name: model,
      isParameterModel: true,
      description: schema.description,
      isNullable: schema.isNullable,
      schemas: [
        for (final member in schema.schemas)
          if (member is ObjectSchema && member.name == null)
            _nameMembers(member, model)
          else
            member,
        if (_acceptsExtras(raw) && _implicitlyOpen(schema.schemas))
          const ObjectSchema(
            properties: [],
            required: [],
            additionalProperties: true,
          ),
      ],
    );
    _namingParameter = false;
    return _hoisted[model] = named;
  }

  /// Whether the parameter `allOf` [raw] takes undeclared keys: it says so, or
  /// it says nothing and starts with an inline object, which on its own would
  /// be a map.
  static bool _acceptsExtras(Map<dynamic, dynamic> raw) {
    final extras = raw['additionalProperties'];
    if (extras != null) return extras == true;
    Object? first = raw;
    while (first is Map && first['allOf'] is List) {
      first = (first['allOf'] as List).first;
    }
    return first == true || first is Map && !first.containsKey(r'$ref');
  }

  /// Whether no member declares an `additionalProperties` policy.
  static bool _implicitlyOpen(List<SchemaObject> members) {
    final seen = Set<AllOfSchema>.identity();
    bool open(SchemaObject member) => switch (member) {
      ObjectSchema() => member.additionalProperties == null,
      AllOfSchema() => !seen.add(member) || member.schemas.every(open),
      AnySchema() => true,
      _ => false,
    };
    return members.every(open);
  }

  static bool _hasObjectMember(AllOfSchema schema) {
    final seen = Set<AllOfSchema>.identity();
    bool visit(SchemaObject member) =>
        member is ObjectSchema ||
        (member is OneOfSchema && member.shared.isNotEmpty) ||
        (member is AllOfSchema &&
            seen.add(member) &&
            member.schemas.any(visit));
    return visit(schema);
  }

  /// Names the inline items of the inline array response [schema] after
  /// [owner], so that they get a model. A component array is left as it is:
  /// it is shared, and its typedef already declares the item type.
  SchemaObject nameResponseItems(SchemaObject schema, String owner) {
    // An inline `allOf` around an inline array is that array.
    if (schema case AllOfSchema(name: null)) {
      final target = aliasTarget(schema);
      if (target is! ArraySchema || target.name != null) return schema;
      final named = nameResponseItems(target, owner);
      return identical(named, target)
          ? schema
          : ArraySchema(
            description: schema.description,
            isNullable: isNullableThroughAliases(schema) || named.isNullable,
            items: (named as ArraySchema).items,
          );
    }
    if (schema is! ArraySchema || schema.name != null) return schema;
    final item = unwrapInlineUnion(schema.items);
    final named = switch (item) {
      ObjectSchema(name: null, properties: [_, ...]) ||
      EnumSchema(name: null) ||
      OneOfSchema(name: null) => _registerHoisted(item, '${owner}Item'),
      // An `allOf` around a lone primitive or array is that value, not a model.
      AllOfSchema(name: null)
          when aliasTarget(item) is! PrimitiveSchema &&
              aliasTarget(item) is! ArraySchema =>
        _registerHoisted(item, '${owner}Item'),
      ArraySchema() ||
      AllOfSchema(name: null) => nameResponseItems(item, '${owner}Item'),
      _ => item,
    };
    return identical(schema.items, named)
        ? schema
        : ArraySchema(
          description: schema.description,
          isNullable: schema.isNullable,
          items: named,
        );
  }

  /// The array of the items of a streamed response, each described by [raw] at
  /// [jsonPointer], named like those of a JSON array response of [owner].
  SchemaObject parseStreamItems(
    Map<String, dynamic> raw,
    String jsonPointer,
    String owner,
  ) => _nameStreamItems(parseWithName(raw, jsonPointer, null), owner);

  /// The schemas a streamed item is one of, each raw with its pointer, for
  /// [nameStreamUnion].
  List<SchemaObject> parseStreamVariants(
    List<(Map<String, dynamic>, String)> variants,
  ) => [
    for (final (raw, pointer) in variants)
      unwrapInlineUnion(parseWithName(raw, pointer, null)),
  ];

  /// [parseStreamItems] for items that are one of [variants]. The union keeps
  /// their order.
  SchemaObject nameStreamUnion(
    List<SchemaObject> variants,
    String owner, {
    required bool isNullable,
  }) => _nameStreamItems(
    OneOfSchema(variants: variants, isNullable: isNullable),
    owner,
  );

  SchemaObject _nameStreamItems(SchemaObject item, String owner) =>
      nameResponseItems(_nameMembers(ArraySchema(items: item), owner), owner);

  String _claimName(String base) {
    var candidate = base;
    var counter = 2;
    while (!_takenClassNames.add(toPascalCase(candidate))) {
      candidate = '$base$counter';
      counter++;
    }
    return candidate;
  }

  /// Names [schema] after [base], suffixed with a counter while the name is
  /// taken, and records it in [_hoisted].
  SchemaObject _registerHoisted(SchemaObject schema, String base) {
    final candidate = _claimName(base);
    final named = _nameMembers(
      _rebuild(
        schema,
        name: candidate,
        description: schema.description,
        isNullable: schema.isNullable,
      ),
      candidate,
    );
    _hoisted[candidate] = named;
    return named;
  }

  /// Normalizes a 3.1/3.2 type array like `['string', 'null']` to
  /// `('string', true)` (effectiveType, isNullable).
  ///
  /// Throws if mixed styles (nullable:true + type array containing null) detected.
  (String?, bool) _normalizeTypeArray(
    List<dynamic> typeArray,
    Map<String, dynamic> raw,
    String pointer,
  ) {
    final hasNullableTrue = raw['nullable'] == true;
    final hasTypeNull = typeArray.contains('null');

    if (hasNullableTrue && hasTypeNull) {
      throw OpenApiParseException(
        'Mixed nullable styles: both "nullable: true" (OpenAPI 3.0) and '
        '"type: [T, null]" (OpenAPI 3.1) are present. Use one style consistently.',
        jsonPointer: pointer,
        sourceSpan: _sourceMap.spanAt(pointer),
      );
    }

    final nonNullTypes = typeArray.where((t) => t != 'null').toList();
    final numeric = _numericTypeOf(nonNullTypes);
    if (numeric != null) return (numeric, hasTypeNull);

    if (!hasTypeNull) {
      // Type array without null (unusual but valid) — use first type
      return (typeArray.isNotEmpty ? typeArray.first as String? : null, false);
    }

    final effective =
        nonNullTypes.length == 1
            ? nonNullTypes.first as String?
            : (nonNullTypes.isEmpty ? null : 'object');
    return (effective, true);
  }

  /// [numericPrimitiveType] when [types] (a type array without `null`) is
  /// `integer` and `number`, in either order; null otherwise.
  String? _numericTypeOf(List<dynamic> types) {
    final set = types.toSet();
    return set.length == 2 && set.containsAll(['integer', 'number'])
        ? numericPrimitiveType
        : null;
  }
}

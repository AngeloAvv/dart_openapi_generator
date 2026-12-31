import 'dart:collection';
import 'dart:convert';

import '../model/openapi_parse_exception.dart';
import '../model/schema_object.dart';
import '../name_registry/name_converter.dart';
import 'ref_resolver.dart';
import 'source_map.dart';

/// Parses raw [Map<String, dynamic>] spec maps into [SchemaObject] instances.
///
/// Implements the discrimination rules from OpenAPI 3.x § Schema Object:
///   1. `$ref` key → resolve the target and apply use-site annotations
///   2. `anyOf` key → [OneOfSchema] without a discriminator (see [_parseAnyOf])
///   3. `allOf` key → [AllOfSchema]
///   4. `oneOf` key → [OneOfSchema] (with optional discriminator validation)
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
/// Inline enums and unions:
///   Inline property enums and unions are named `<Owner><Property>` and
///   generated like components. The hoisted schemas are exposed through
///   [hoistedSchemas]; the caller registers them next to the component schemas.
///
/// One instance per parse invocation. Holds a [RefResolver] for `$ref` delegation.
final class SchemaParser {
  final SourceMap _sourceMap;
  final RefResolver _refResolver;

  /// Hoisted schemas by their `<Owner>.<property>` key, so that a schema parsed
  /// twice (once as a component, once through a `$ref`) hoists once.
  final _hoistedByKey = <(String, String), SchemaObject>{};

  /// Every hoisted schema by its spec name.
  final _hoisted = <String, SchemaObject>{};

  /// PascalCase forms of every name taken so far (a component schema or an
  /// earlier hoisted schema): two spec names with the same PascalCase form would
  /// be the same Dart class.
  final Set<String> _takenClassNames;

  final String specVersion;

  /// [reservedNames] are the component names a hoisted schema must avoid.
  SchemaParser(
    this._sourceMap,
    this._refResolver, {
    Set<String> reservedNames = const {},
    this.specVersion = '3.0',
  }) : _takenClassNames = {...reservedNames.map(toPascalCase)} {
    // Wire the mutual dependency
    _refResolver.bindParser(this);
  }

  /// Takes [names] out of the spec names a `$ref` pointer or a hoisted schema may
  /// be given: the names of models generated for inline operation bodies.
  void reserveClassNames(Iterable<String> names) {
    _takenClassNames.addAll(names.map(toPascalCase));
  }

  /// A spec name for a schema reached through a `$ref` pointer: [base] in
  /// PascalCase, suffixed with a counter while the name is taken.
  String allocateClassName(String base) {
    final pascal = toPascalCase(base);
    final candidate = _availableName(pascal);
    _takenClassNames.add(toPascalCase(candidate));
    return candidate;
  }

  /// Enums and unions hoisted out of inline property schemas so far, by spec name.
  Map<String, SchemaObject> get hoistedSchemas => Map.unmodifiable(_hoisted);

  /// Parses [raw] at [jsonPointer] into a [SchemaObject].
  ///
  /// [name] is optional component name when resolved from `$ref`;
  /// pass `null` for inline schemas.
  ///
  /// [owner] names the schema an inline object belongs to when it has no
  /// [name] of its own (the inline body of an operation), and is the prefix of
  /// the inline enums hoisted out of its properties.
  SchemaObject parse(
    Map<String, dynamic> raw,
    String jsonPointer, {
    String? name,
    String? owner,
  }) {
    return parseWithName(raw, jsonPointer, name, owner: owner);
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

  static String? _useSiteDescription(Map raw) =>
      (raw['description'] ?? (raw[r'$ref'] is String ? raw['summary'] : null))
          as String?;

  /// Internal entry point used by [RefResolver] to pass the resolved component name.
  SchemaObject parseWithName(
    Map<String, dynamic> raw,
    String jsonPointer,
    String? name, {
    String? owner,
    bool inherit = false,
    bool isParameter = false,
  }) {
    // Resolve the target without changing the schema shared by other uses.
    final ref = raw[r'$ref'];
    if (ref is String) {
      final target = _refResolver.resolve(ref, jsonPointer, inherit: inherit);
      return _rebuild(
        target,
        description: _useSiteDescription(raw) ?? target.description,
        isNullable: target.isNullable || raw['nullable'] == true,
      );
    }

    // 2. anyOf → OneOfSchema (see _parseAnyOf)
    if (raw.containsKey('anyOf')) {
      return _parseAnyOf(raw, jsonPointer, name);
    }

    // 3. allOf → AllOfSchema
    if (raw.containsKey('allOf')) {
      return _parseAllOf(
        raw,
        jsonPointer,
        name,
        owner,
        isParameter: isParameter,
      );
    }

    // 4. oneOf → OneOfSchema
    if (raw.containsKey('oneOf')) {
      return _parseOneOf(raw, jsonPointer, name);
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
        return _parseAnyOf(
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
      return _parseObject(raw, jsonPointer, name, isNullable, owner);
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
        format: raw['format'] as String?,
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
    String? name,
    String? owner, {
    bool isParameter = false,
  }) {
    final allOfList = raw['allOf'] as List?;
    if (allOfList == null || allOfList.isEmpty) {
      throw OpenApiParseException(
        '"allOf" must be a non-empty list of schemas.',
        jsonPointer: '$pointer/allOf',
        sourceSpan: _sourceMap.spanAt('$pointer/allOf'),
      );
    }
    // `properties` and a typed `additionalProperties` declared beside the
    // `allOf` of a component or a parameter are one more object member. It goes
    // first, so that on a name conflict its property is the one kept when the members
    // are merged. A `required`-only sibling adds no fields but still makes
    // inherited ones required. A boolean `additionalProperties` adds nothing
    // by itself. When no member is an object (an alias of an enum, a primitive
    // or an array) the siblings are ignored, so the alias keeps being typed as
    // the schema it references. An inline wrapper (a property, an array item)
    // ignores siblings altogether.
    final siblingProperties = raw['properties'];
    final siblingRequired = raw['required'];
    final addsMembers =
        (siblingProperties is Map && siblingProperties.isNotEmpty) ||
        (siblingRequired is List && siblingRequired.isNotEmpty) ||
        raw['additionalProperties'] is Map;
    // Siblings that only declare the schema an object (`type: object`, a
    // boolean `additionalProperties`, an empty `properties`) add no member of
    // their own, but keep an `allOf` of only untyped members an object class
    // instead of an untyped alias.
    final rawType = raw['type'];
    final normalizedType =
        rawType is List ? _normalizeTypeArray(rawType, raw, pointer) : null;
    final effectiveType = normalizedType != null ? normalizedType.$1 : rawType;
    final allOfNullable = raw['nullable'] == true || normalizedType?.$2 == true;
    final definesObject =
        effectiveType == 'object' ||
        raw.containsKey('additionalProperties') ||
        raw.containsKey('properties') ||
        raw.containsKey('required');
    // A single-reference inline wrapper keeps its component's public type.
    // Only a merged parameter owns sibling fields and their inline enums.
    final wrapsReference =
        allOfList.length == 1 &&
        allOfList.single is Map &&
        (allOfList.single as Map)[r'$ref'] is String;
    final hasSiblings =
        (name != null || (isParameter && !wrapsReference)) &&
        (addsMembers || definesObject);
    // The siblings are parsed before the members: they win a name conflict
    // when merged, so their inline enums must claim the hoisted names first.
    // Whether they apply depends on the members, so what they hoisted is taken
    // back when it turns out they do not.
    final byKeyBefore = _hoistedByKey.keys.toSet();
    final sibling =
        hasSiblings
            ? _parseObject(
              {
                for (final key in const [
                  'properties',
                  'required',
                  'additionalProperties',
                ])
                  if (raw.containsKey(key)) key: raw[key],
              },
              pointer,
              null,
              false,
              name,
            )
            : null;
    // Only the enums the siblings declare themselves are theirs to take back:
    // the ones hoisted while resolving a `$ref` belong to its target, which
    // stays cached and keeps pointing at them.
    final siblingByKey = {
      for (final key in _hoistedByKey.keys)
        if (!byKeyBefore.contains(key) && key.$1 == name) key,
    };
    final schemas = <SchemaObject>[];
    for (var i = 0; i < allOfList.length; i++) {
      schemas.add(
        parseWithName(
          Map<String, dynamic>.from(allOfList[i] as Map),
          '$pointer/allOf/$i',
          null,
          owner: name ?? owner,
          inherit: true,
        ),
      );
    }
    // An untyped member constrains nothing, so beside siblings it is dropped
    // and the siblings stay the object; alone it keeps the alias untyped.
    final untypedMembers = schemas.where(isUntypedSchema).toList();
    final composesObject = schemas.any(
      (schema) =>
          schema is ObjectSchema ||
          (schema is AllOfSchema && !isUntypedSchema(schema)),
    );
    if (sibling != null &&
        (addsMembers
            ? composesObject || untypedMembers.isNotEmpty
            : !composesObject && untypedMembers.isNotEmpty)) {
      schemas.removeWhere(untypedMembers.contains);
      schemas.insert(0, sibling);
    } else if (sibling != null) {
      for (final key in siblingByKey) {
        final hoisted = _hoistedByKey.remove(key)!;
        _hoisted.remove(hoisted.name);
        _takenClassNames.remove(toPascalCase(hoisted.name!));
      }
    }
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
    if (schemas.length == 1 && schemas.first.name != null) {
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

  SchemaObject _parseOneOf(
    Map<String, dynamic> raw,
    String pointer,
    String? name,
  ) {
    final oneOfList = raw['oneOf'] as List?;
    if (oneOfList == null || oneOfList.isEmpty) {
      throw OpenApiParseException(
        '"oneOf" must be a non-empty list of schemas.',
        jsonPointer: '$pointer/oneOf',
        sourceSpan: _sourceMap.spanAt('$pointer/oneOf'),
      );
    }
    final variants = _parseBranches(oneOfList, '$pointer/oneOf');
    return _buildUnion(raw, pointer, name, variants, keyword: 'oneOf');
  }

  /// Parses an `anyOf` schema.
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
  SchemaObject _parseAnyOf(
    Map<String, dynamic> raw,
    String pointer,
    String? name,
  ) {
    final anyOfList = raw['anyOf'];
    if (anyOfList is! List || anyOfList.isEmpty) {
      throw OpenApiParseException(
        '"anyOf" must be a non-empty list of schemas.',
        jsonPointer: '$pointer/anyOf',
        sourceSpan: _sourceMap.spanAt('$pointer/anyOf'),
      );
    }
    final type = raw['type'];
    if (type is List) _normalizeTypeArray(type, raw, pointer);
    final all = _parseBranches(anyOfList, '$pointer/anyOf');
    if (type == 'null' ||
        (type is List && type.isNotEmpty && type.every((t) => t == 'null'))) {
      if (all.any(
        (v) =>
            v is NullSchema ||
            v.isNullable ||
            isUntypedSchema(v) ||
            unionAdmitsNull(v),
      )) {
        return NullSchema(
          name: name,
          description: raw['description'] as String?,
        );
      }
      throw OpenApiParseException(
        'The "type" beside "anyOf" only allows null, which every branch excludes: no value is valid.',
        jsonPointer: pointer,
        sourceSpan: _sourceMap.spanAt(pointer),
      );
    }
    // Index of each kept branch in the spec, for diagnostics.
    final sourceIndices = [
      for (var i = 0; i < all.length; i++)
        if (all[i] is! NullSchema) i,
    ];
    final variants = [for (final i in sourceIndices) all[i]];
    final hasNullBranch = variants.length != all.length;
    // `null` is valid when any branch accepts it: a `{type: 'null'}` branch,
    // `nullable: true` on the anyOf, or a branch that is nullable itself
    // (`{type: [string, 'null']}`, `{nullable: true}`, a nullable `$ref`) —
    // unless a `type` next to the anyOf rules it out (`type: object`).
    final isNullable =
        raw['nullable'] == true ||
        (_siblingTypeAllowsNull(raw) &&
            (hasNullBranch || variants.any((v) => v.isNullable)));

    if (variants.isEmpty) {
      // anyOf: [{type: null}] — only null is valid, unless a `type` beside the
      // anyOf rules null out too, and then nothing is.
      if (!isNullable) {
        throw OpenApiParseException(
          '"anyOf" only allows null, which the "type" beside it excludes: no '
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
      keyword: 'anyOf',
      isNullable: isNullable,
      sourceIndices: sourceIndices,
    );
  }

  /// Whether the `type` next to a composition keyword lets `null` through:
  /// true when there is none, or when it is `'null'` or a type array that
  /// lists `'null'`. A value must match both the `type` and the composition.
  bool _siblingTypeAllowsNull(Map<String, dynamic> raw) =>
      switch (raw['type']) {
        null => true,
        final List<dynamic> types => types.contains('null'),
        final type => type == 'null',
      };

  List<SchemaObject> _parseBranches(List<dynamic> branches, String pointer) {
    return [
      for (var i = 0; i < branches.length; i++)
        switch (branches[i]) {
          final Map<dynamic, dynamic> branch => parseWithName(
            Map<String, dynamic>.from(branch),
            '$pointer/$i',
            null,
          ),
          final branch =>
            throw OpenApiParseException(
              'A branch must be a schema object, not ${branch is bool ? 'the '
                      'boolean schema `$branch`' : '`$branch`'}.',
              jsonPointer: '$pointer/$i',
              sourceSpan: _sourceMap.spanAt('$pointer/$i'),
            ),
        },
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
    bool isNullable = false,
    List<int>? sourceIndices,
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
      return _collapseBranch(
        variants.single,
        raw['description'] as String?,
        isNullable,
        // An anyOf has already weighed its branch against the `type` beside
        // it (see [_parseAnyOf]); a oneOf keeps a nullable branch nullable.
        exact: keyword == 'anyOf',
      );
    }

    // `int | float`: a union of `integer` and `number` branches is a `num`,
    // whichever keyword spells it. Dart has the union built in, so it needs no
    // sealed wrapper (see [numericPrimitiveType]).
    // A `oneOf` keeps its `{type: 'null'}` branches as variants (an anyOf has
    // already dropped them), so they are set aside here: `int | float | None`
    // is a `num?` with either keyword.
    final nonNull = variants.where((v) => v is! NullSchema).toList();
    if (raw['discriminator'] == null && _isIntegerOrNumber(nonNull)) {
      final type = raw['type'];
      final integerOnly =
          type == 'integer' ||
          (type is List &&
              type.contains('integer') &&
              !type.contains('number'));
      return PrimitiveSchema(
        name: name,
        description: raw['description'] as String?,
        primitiveType: integerOnly ? 'integer' : numericPrimitiveType,
        // An anyOf has already weighed its branches against the `type` beside
        // it (see [_parseAnyOf]).
        isNullable:
            keyword == 'anyOf'
                ? isNullable
                : isNullable ||
                    nonNull.length != variants.length ||
                    nonNull.any((v) => v.isNullable),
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
      _validateDiscriminator(
        variants,
        discriminatorPropertyName,
        pointer,
        keyword,
        sourceIndices,
      );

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
  bool _isIntegerOrNumber(List<SchemaObject> variants) {
    const numeric = {'integer', 'number', numericPrimitiveType};
    final types = <String>{};
    for (final v in variants) {
      if (v is! PrimitiveSchema || !numeric.contains(v.primitiveType)) {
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
  /// declares one of its own) and nullability: [nullable] when [exact],
  /// otherwise nullable when either the union or [branch] is.
  SchemaObject _collapseBranch(
    SchemaObject branch,
    String? description,
    bool nullable, {
    bool exact = false,
  }) {
    if (branch.name != null) {
      if (exact && !nullable && branch.isNullable) {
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
      isNullable: exact ? nullable : branch.isNullable || nullable,
    );
  }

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
    List<int>? sourceIndices,
  ) {
    for (var v = 0; v < variants.length; v++) {
      final variant = variants[v];
      // The branch's index in the spec: an anyOf has dropped its null
      // branches from [variants].
      final i = sourceIndices?[v] ?? v;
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
    if (itemsRaw is! Map && specVersion.startsWith('3.0')) {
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
        itemSchema is Map
            ? parseWithName(
              Map<String, dynamic>.from(itemSchema),
              itemPointer,
              null,
            )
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
  };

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

  ObjectSchema _parseObject(
    Map<String, dynamic> raw,
    String pointer,
    String? name,
    bool isNullable,
    String? owner,
  ) {
    final rawProperties = raw['properties'] as Map?;
    final requiredList = (raw['required'] as List? ?? []).cast<String>();
    final properties = <SchemaProperty>[];

    if (rawProperties != null) {
      rawProperties.forEach((key, value) {
        final propName = key.toString();
        final propPointer = '$pointer/properties/$propName';
        var propSchema = parseWithName(
          Map<String, dynamic>.from(value as Map),
          propPointer,
          null,
        );
        final ownerName = name ?? owner;
        if (ownerName != null) {
          propSchema = _hoistInlineSchemas(propSchema, ownerName, propName);
        }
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

    // additionalProperties: can be bool or schema map (OpenAPI 3.x §4.7.24)
    Object? additionalProperties;
    final rawAdditional = raw['additionalProperties'];
    if (rawAdditional is bool) {
      additionalProperties = rawAdditional;
    } else if (rawAdditional is Map) {
      additionalProperties = parseWithName(
        Map<String, dynamic>.from(rawAdditional),
        '$pointer/additionalProperties',
        null,
      );
    }

    return ObjectSchema(
      name: name,
      description: _descriptionOf(raw, name),
      properties: properties,
      required: requiredList,
      additionalProperties: additionalProperties,
      isNullable: isNullable,
    );
  }

  /// Replaces the inline enum or union [schema] of property [propName] of [ownerName]
  /// with a named one, `<Owner><Property>`, and registers it in [hoistedSchemas].
  ///
  /// Looks through arrays (`type: array, items: {enum: [...]}`). Named schemas
  /// are returned untouched: they are shared component instances, not inline
  /// declarations.
  SchemaObject _hoistInlineSchemas(
    SchemaObject schema,
    String ownerName,
    String propName,
  ) {
    if (schema.name != null) return schema;
    switch (schema) {
      case EnumSchema() || OneOfSchema():
        final key = (ownerName, propName);
        return _hoistedByKey[key] ??= _registerHoisted(
          schema,
          '${toPascalCase(ownerName)}${toPascalCase(propName)}',
        );
      case ArraySchema(:final items):
        final hoisted = _hoistInlineSchemas(items, ownerName, propName);
        if (identical(hoisted, items)) return schema;
        return ArraySchema(
          description: schema.description,
          isNullable: schema.isNullable,
          items: hoisted,
        );
      default:
        return schema;
    }
  }

  /// The inline union an inline `allOf` only wraps, which has a class where the
  /// `allOf` would have one with no fields; any other [schema] as it is.
  SchemaObject unwrapInlineUnion(SchemaObject schema) {
    if (schema is! AllOfSchema || schema.name != null) return schema;
    final target = aliasTarget(schema);
    if (target is! OneOfSchema || target.name != null) return schema;
    return _rebuild(
      target,
      description: schema.description ?? target.description,
      isNullable: isNullableThroughAliases(schema),
    );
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
    final schema = parseWithName(raw, pointer, null, isParameter: true);
    if (schema is! AllOfSchema ||
        schema.name != null ||
        schema.schemas.length < 2 ||
        !_hasObjectMember(schema)) {
      return schema;
    }
    // Inline fields are hoisted only now: a reference resolved while parsing
    // the members can have taken the preferred name.
    final model = allocateClassName('$owner${toPascalCase(name)}Parameter');
    return _hoisted[model] = AllOfSchema(
      name: model,
      isParameterModel: true,
      description: schema.description,
      isNullable: schema.isNullable,
      schemas: [
        for (final member in schema.schemas)
          if (member is ObjectSchema && member.name == null)
            _nameParameterFields(member, model)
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
  }

  ObjectSchema _nameParameterFields(ObjectSchema member, String model) =>
      ObjectSchema(
        description: member.description,
        isNullable: member.isNullable,
        required: member.required,
        additionalProperties: member.additionalProperties,
        properties: [
          for (final field in member.properties)
            SchemaProperty(
              specName: field.specName,
              schema: _hoistInlineSchemas(field.schema, model, field.specName),
              description: field.description,
              isRequired: field.isRequired,
              isReadOnly: field.isReadOnly,
              isWriteOnly: field.isWriteOnly,
              constraints: field.constraints,
            ),
        ],
      );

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
    return first is Map && !first.containsKey(r'$ref');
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

  String _availableName(String base) {
    var candidate = base;
    var counter = 2;
    while (_takenClassNames.contains(toPascalCase(candidate))) {
      candidate = '$base$counter';
      counter++;
    }
    return candidate;
  }

  /// Names [schema] after [base], suffixed with a counter while the name is
  /// taken, and records it in [_hoisted].
  SchemaObject _registerHoisted(SchemaObject schema, String base) {
    final candidate = _availableName(base);
    _takenClassNames.add(toPascalCase(candidate));
    final named = _rebuild(
      schema,
      name: candidate,
      description: schema.description,
      isNullable: schema.isNullable,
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

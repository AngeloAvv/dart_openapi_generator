import '../model/openapi_parse_exception.dart';
import '../model/schema_object.dart';
import '../name_registry/name_converter.dart';
import 'ref_resolver.dart';
import 'source_map.dart';

/// Parses raw [Map<String, dynamic>] spec maps into [SchemaObject] instances.
///
/// Implements the discrimination rules from OpenAPI 3.x § Schema Object:
///   1. `$ref` key → delegate to [RefResolver] (FIRST; overrides all sibling keys in 3.0)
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
///
/// Inline enums:
///   An `enum` declared inline on a property of a named (or body-owned) object
///   is hoisted into a named [EnumSchema] called `<Owner><Property>` (e.g.
///   `TicketStatus`), so it is generated as an enum class exactly like a
///   `$ref` to a component enum. The hoisted schemas are exposed through
///   [hoistedEnums]; the caller registers them next to the component schemas.
///
/// One instance per parse invocation. Holds a [RefResolver] for `$ref` delegation.
final class SchemaParser {
  final SourceMap _sourceMap;
  final RefResolver _refResolver;

  /// Hoisted enums by their `<Owner>.<property>` key, so that a schema parsed
  /// twice (once as a component, once through a `$ref`) hoists once.
  final _hoistedByKey = <String, EnumSchema>{};

  /// Every hoisted enum by its spec name.
  final _hoisted = <String, EnumSchema>{};

  /// PascalCase forms of every name taken so far (a component schema or an
  /// earlier hoisted enum): two spec names with the same PascalCase form would
  /// be the same Dart class.
  final Set<String> _takenClassNames;

  /// [reservedNames] are the spec names a hoisted enum must not take: the
  /// component schemas.
  SchemaParser(
    this._sourceMap,
    this._refResolver, {
    Set<String> reservedNames = const {},
  }) : _takenClassNames = {...reservedNames.map(toPascalCase)} {
    // Wire the mutual dependency
    _refResolver.bindParser(this);
  }

  /// Enums hoisted out of inline property schemas so far, by spec name.
  Map<String, EnumSchema> get hoistedEnums => Map.unmodifiable(_hoisted);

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

  /// Internal entry point used by [RefResolver] to pass the resolved component name.
  SchemaObject parseWithName(
    Map<String, dynamic> raw,
    String jsonPointer,
    String? name, {
    String? owner,
  }) {
    // 1. $ref takes priority over all sibling keys (OpenAPI 3.0 rule; Pitfall 3)
    final ref = raw[r'$ref'];
    if (ref is String) {
      return _refResolver.resolve(ref, jsonPointer);
    }

    // 2. anyOf → OneOfSchema (see _parseAnyOf)
    if (raw.containsKey('anyOf')) {
      return _parseAnyOf(raw, jsonPointer, name);
    }

    // 3. allOf → AllOfSchema
    if (raw.containsKey('allOf')) {
      return _parseAllOf(raw, jsonPointer, name, owner);
    }

    // 4. oneOf → OneOfSchema
    if (raw.containsKey('oneOf')) {
      return _parseOneOf(raw, jsonPointer, name);
    }

    final type = raw['type'];

    // Handle 3.1/3.2 type arrays: type: [T, 'null'] — extract effective type for dispatch
    // NOTE: normalise BEFORE the enum branch so that nullable 3.1 enums
    // (e.g. {type: ['string','null'], enum: [...]}) are detected correctly.
    String? effectiveType;
    bool isNullable;
    if (type is List) {
      final normalized = _normalizeTypeArray(type, raw, jsonPointer);
      effectiveType = normalized.$1;
      isNullable = normalized.$2;
    } else {
      effectiveType = type as String?;
      isNullable = raw['nullable'] == true;
    }

    // 5. enum → EnumSchema (check BEFORE type check; enum coexists with type:string)
    if (raw.containsKey('enum')) {
      return _parseEnum(raw, jsonPointer, name, isNullable);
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
      return NullSchema(name: name, description: raw['description'] as String?);
    }

    // 7. type: array OR items key present → ArraySchema
    if (effectiveType == 'array' || raw.containsKey('items')) {
      return _parseArray(raw, jsonPointer, name, isNullable);
    }

    // 8. type: object OR properties present OR no type (implicit object) → ObjectSchema
    // IMPORTANT: type==null with no enum/array/oneOf/allOf = implicit object (Pitfall 6)
    if (effectiveType == 'object' ||
        raw.containsKey('properties') ||
        (effectiveType == null &&
            !raw.containsKey('enum') &&
            !raw.containsKey('oneOf') &&
            !raw.containsKey('allOf'))) {
      return _parseObject(raw, jsonPointer, name, isNullable, owner);
    }

    // 9. Primitive types
    const primitives = {'string', 'integer', 'number', 'boolean'};
    if (effectiveType != null && primitives.contains(effectiveType)) {
      return PrimitiveSchema(
        name: name,
        description: raw['description'] as String?,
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
      'or a composition keyword (allOf, oneOf).',
      jsonPointer: '$jsonPointer/type',
      sourceSpan: _sourceMap.spanAt('$jsonPointer/type'),
    );
  }

  // --- Private helpers ---

  AllOfSchema _parseAllOf(
    Map<String, dynamic> raw,
    String pointer,
    String? name,
    String? owner,
  ) {
    final allOfList = raw['allOf'] as List?;
    if (allOfList == null || allOfList.isEmpty) {
      throw OpenApiParseException(
        '"allOf" must be a non-empty list of schemas.',
        jsonPointer: '$pointer/allOf',
        sourceSpan: _sourceMap.spanAt('$pointer/allOf'),
      );
    }
    // `properties` and a typed `additionalProperties` declared beside the
    // `allOf` of a component schema are one more object member. It goes first,
    // so that on a name conflict its property is the one kept when the members
    // are merged. A `required`-only sibling adds no fields but still makes
    // inherited ones required. A boolean `additionalProperties` adds nothing
    // by itself. When no member is an object (an alias of an enum, a primitive
    // or an array) the siblings are ignored, so the alias keeps being typed as
    // the schema it references. An inline wrapper (a property, an array item)
    // ignores siblings altogether.
    final siblingProperties = raw['properties'];
    final siblingRequired = raw['required'];
    final hasSiblings =
        name != null &&
        ((siblingProperties is Map && siblingProperties.isNotEmpty) ||
            (siblingRequired is List && siblingRequired.isNotEmpty) ||
            raw['additionalProperties'] is Map);
    // The siblings are parsed before the members: they win a name conflict
    // when merged, so their inline enums must claim the hoisted names first.
    // Whether they apply depends on the members, so what they hoisted is taken
    // back when it turns out they do not.
    final hoistedBefore = _hoisted.keys.toSet();
    final byKeyBefore = _hoistedByKey.keys.toSet();
    final takenBefore = _takenClassNames.toSet();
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
    final siblingHoisted = _hoisted.keys.toSet().difference(hoistedBefore);
    final siblingByKey = _hoistedByKey.keys.toSet().difference(byKeyBefore);
    final siblingTaken = _takenClassNames.difference(takenBefore);
    final schemas = <SchemaObject>[];
    for (var i = 0; i < allOfList.length; i++) {
      schemas.add(
        parseWithName(
          Map<String, dynamic>.from(allOfList[i] as Map),
          '$pointer/allOf/$i',
          null,
          owner: name ?? owner,
        ),
      );
    }
    final composesObject = schemas.any(
      (schema) => schema is ObjectSchema || schema is AllOfSchema,
    );
    if (sibling != null && composesObject) {
      schemas.insert(0, sibling);
    } else if (sibling != null) {
      siblingHoisted.forEach(_hoisted.remove);
      siblingByKey.forEach(_hoistedByKey.remove);
      _takenClassNames.removeAll(siblingTaken);
    }
    // OpenAPI 3.0 nullable $ref wrapper: { type: object, allOf: [{$ref}], nullable: true }
    // When allOf has exactly one entry that resolved to a named schema, propagate
    // the resolved name and outer nullable flag so _dartType/fromJson/toJson
    // can emit the correct class name instead of 'dynamic'.
    if (schemas.length == 1 && schemas.first.name != null) {
      return AllOfSchema(
        name: schemas.first.name,
        description: raw['description'] as String?,
        schemas: schemas,
        isNullable: raw['nullable'] == true,
      );
    }
    return AllOfSchema(
      name: name,
      description: raw['description'] as String?,
      schemas: schemas,
      isNullable: raw['nullable'] == true,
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
  /// exactly like a `oneOf`: a sealed class whose `fromJson` tries each branch
  /// in order (or dispatches on a `discriminator`, when one is declared). The
  /// one behavioral difference is that a payload matching several branches is
  /// not an error: the first branch in generation order wins.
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
    final anyOfList = raw['anyOf'] as List?;
    if (anyOfList == null || anyOfList.isEmpty) {
      throw OpenApiParseException(
        '"anyOf" must be a non-empty list of schemas.',
        jsonPointer: '$pointer/anyOf',
        sourceSpan: _sourceMap.spanAt('$pointer/anyOf'),
      );
    }
    final all = _parseBranches(anyOfList, '$pointer/anyOf');
    final variants = all.where((v) => v is! NullSchema).toList();
    final hasNullBranch = variants.length != all.length;
    final isNullable = hasNullBranch || raw['nullable'] == true;

    if (variants.isEmpty) {
      // anyOf: [{type: null}] — only null is valid.
      return NullSchema(name: name, description: raw['description'] as String?);
    }

    if (variants.length == 1 && name == null && raw['discriminator'] == null) {
      final only = variants.single;
      if (only.name != null) {
        // A `$ref` branch is the shared component instance and must not be
        // mutated. Wrap it the same way as the OpenAPI 3.0 idiom
        // `{allOf: [{$ref}], nullable: true}` (see [_parseAllOf]).
        return AllOfSchema(
          name: only.name,
          description: raw['description'] as String?,
          schemas: [only],
          isNullable: isNullable,
        );
      }
      return _withNullable(
        _withDescription(only, raw['description'] as String?),
        isNullable,
      );
    }

    return _buildUnion(
      raw,
      pointer,
      name,
      variants,
      keyword: 'anyOf',
      collapseSingle: false,
      isNullable: isNullable,
    );
  }

  List<SchemaObject> _parseBranches(List<dynamic> branches, String pointer) {
    return [
      for (var i = 0; i < branches.length; i++)
        parseWithName(
          Map<String, dynamic>.from(branches[i] as Map),
          '$pointer/$i',
          null,
        ),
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
    bool collapseSingle = true,
    bool isNullable = false,
  }) {
    // A single-branch oneOf in an inline position (a parameter, a body) is just
    // that branch with extra ceremony: collapse it instead of generating a
    // sealed wrapper with one case. Named schemas are left alone — collapsing
    // '#/components/schemas/Foo: {oneOf: [Bar]}' would make Foo disappear.
    //
    // The wrapper's own keywords do not survive the collapse, with one
    // exception: its `description` is carried onto the branch when the branch
    // is inline and has none of its own (see [_withDescription]), so the
    // documentation the spec author wrote on the wrapper still reaches the
    // generated code. Deliberately NOT carried over:
    //   - `description` onto a `$ref` branch — that branch IS the shared
    //     component instance, and the component's own description wins;
    //   - `description` when the branch already declares one — the more
    //     specific text wins;
    //   - `nullable` / `type: [T, 'null']` on the wrapper — [OneOfSchema] has
    //     no nullability of its own today (the parser never populates
    //     `isNullable` for `oneOf`), so nothing is lost relative to the
    //     non-collapsed path. If `oneOf` ever gains nullability support, it
    //     must be propagated here too.
    if (collapseSingle &&
        variants.length == 1 &&
        name == null &&
        raw['discriminator'] == null) {
      return _withDescription(variants.first, raw['description'] as String?);
    }

    // Discriminator (optional)
    final discriminatorMap = raw['discriminator'] as Map?;
    String? discriminatorPropertyName;
    Map<String, String>? discriminatorMapping;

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
        discriminatorMapping = Map<String, String>.from(
          rawMapping.map((k, v) => MapEntry(k.toString(), v.toString())),
        );
      }

      // Validate discriminator: every resolved variant must have the property
      // Run AFTER resolution (variants list is now resolved) — Pitfall 7
      _validateDiscriminator(
        variants,
        discriminatorPropertyName,
        pointer,
        keyword,
      );
    }

    return OneOfSchema(
      name: name,
      description: raw['description'] as String?,
      isNullable: isNullable,
      variants: variants,
      discriminatorPropertyName: discriminatorPropertyName,
      discriminatorMapping: discriminatorMapping,
    );
  }

  /// Validation keywords documented on a generated field, in the order the
  /// spec lists them. See [SchemaProperty.constraints].
  static const _constraintKeywords = {
    'minimum',
    'maximum',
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
    return {
      for (final e in rawSchema.entries)
        if (_constraintKeywords.contains(e.key) && e.value != null)
          e.key as String: e.value as Object,
    };
  }

  /// Returns [schema] with `isNullable: true` when [nullable] is set, or
  /// [schema] unchanged otherwise (or when it is a named component, which is
  /// shared and must not change; callers wrap those in an [AllOfSchema]).
  SchemaObject _withNullable(SchemaObject schema, bool nullable) {
    if (!nullable || schema.isNullable || schema.name != null) return schema;
    return switch (schema) {
      ObjectSchema() => ObjectSchema(
        description: schema.description,
        isNullable: true,
        properties: schema.properties,
        required: schema.required,
        additionalProperties: schema.additionalProperties,
      ),
      EnumSchema() => EnumSchema(
        description: schema.description,
        isNullable: true,
        enumType: schema.enumType,
        values: schema.values,
      ),
      PrimitiveSchema() => PrimitiveSchema(
        description: schema.description,
        isNullable: true,
        primitiveType: schema.primitiveType,
        format: schema.format,
        contentMediaType: schema.contentMediaType,
        contentEncoding: schema.contentEncoding,
      ),
      ArraySchema() => ArraySchema(
        description: schema.description,
        isNullable: true,
        items: schema.items,
      ),
      AllOfSchema() => AllOfSchema(
        description: schema.description,
        isNullable: true,
        schemas: schema.schemas,
      ),
      OneOfSchema() => OneOfSchema(
        description: schema.description,
        isNullable: true,
        variants: schema.variants,
        discriminatorPropertyName: schema.discriminatorPropertyName,
        discriminatorMapping: schema.discriminatorMapping,
      ),
      _ => schema,
    };
  }

  /// Returns [schema] carrying [description], or [schema] unchanged when the
  /// description cannot be applied.
  ///
  /// [SchemaObject] and its subtypes are immutable and have no `copyWith`, so
  /// the carrier is a rebuild of the same subtype with the same fields. It is
  /// applied only to inline schemas (`name == null`) that declare no
  /// description of their own; a named schema is the instance shared by every
  /// `$ref` to that component, and overwriting its description here would leak
  /// one call site's wording into all the others. The cyclic-ref sentinel is
  /// private to the model library and is returned untouched.
  SchemaObject _withDescription(SchemaObject schema, String? description) {
    if (description == null ||
        schema.name != null ||
        schema.description != null) {
      return schema;
    }
    return switch (schema) {
      ObjectSchema() => ObjectSchema(
        description: description,
        isNullable: schema.isNullable,
        properties: schema.properties,
        required: schema.required,
        additionalProperties: schema.additionalProperties,
      ),
      EnumSchema() => EnumSchema(
        description: description,
        isNullable: schema.isNullable,
        enumType: schema.enumType,
        values: schema.values,
      ),
      PrimitiveSchema() => PrimitiveSchema(
        description: description,
        isNullable: schema.isNullable,
        primitiveType: schema.primitiveType,
        format: schema.format,
        contentMediaType: schema.contentMediaType,
        contentEncoding: schema.contentEncoding,
      ),
      ArraySchema() => ArraySchema(
        description: description,
        isNullable: schema.isNullable,
        items: schema.items,
      ),
      AllOfSchema() => AllOfSchema(
        description: description,
        isNullable: schema.isNullable,
        schemas: schema.schemas,
      ),
      OneOfSchema() => OneOfSchema(
        description: description,
        isNullable: schema.isNullable,
        variants: schema.variants,
        discriminatorPropertyName: schema.discriminatorPropertyName,
        discriminatorMapping: schema.discriminatorMapping,
      ),
      NullSchema() => NullSchema(description: description),
      // Cyclic-ref sentinel: not constructible from here.
      _ => schema,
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
  ) {
    for (var i = 0; i < variants.length; i++) {
      final variant = variants[i];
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

  EnumSchema _parseEnum(
    Map<String, dynamic> raw,
    String pointer,
    String? name,
    bool isNullable,
  ) {
    final values = (raw['enum'] as List? ?? []).cast<dynamic>();
    // For 3.1 type arrays (e.g. ['string','null']), the effective type has
    // already been extracted; fall back to the raw string type or 'string'.
    final rawType = raw['type'];
    final enumType =
        rawType is String ? rawType : (rawType is List ? null : null);
    return EnumSchema(
      name: name,
      description: raw['description'] as String?,
      enumType: enumType ?? 'string',
      values: values,
      isNullable: isNullable,
    );
  }

  ArraySchema _parseArray(
    Map<String, dynamic> raw,
    String pointer,
    String? name,
    bool isNullable,
  ) {
    final itemsRaw = raw['items'];
    if (itemsRaw == null) {
      throw OpenApiParseException(
        'Array schema is missing required "items" field.',
        jsonPointer: '$pointer/items',
        sourceSpan: _sourceMap.spanAt('$pointer/items'),
      );
    }
    final items = parseWithName(
      Map<String, dynamic>.from(itemsRaw as Map),
      '$pointer/items',
      null,
    );
    return ArraySchema(
      name: name,
      description: raw['description'] as String?,
      items: items,
      isNullable: isNullable,
    );
  }

  ObjectSchema _parseObject(
    Map<String, dynamic> raw,
    String pointer,
    String? name,
    bool isNullable,
    String? owner,
  ) {
    // Validate name is not digit-leading (PARSE-10)
    if (name != null && RegExp(r'^\d').hasMatch(name)) {
      throw OpenApiParseException(
        'Schema name "$name" starts with a digit, which is not a valid Dart identifier. '
        'Rename the schema in your OpenAPI spec '
        '(e.g., "${name}Schema" or "The$name").',
        jsonPointer: pointer,
        sourceSpan: _sourceMap.spanAt(pointer),
      );
    }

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
          propSchema = _hoistInlineEnums(propSchema, ownerName, propName);
        }
        properties.add(
          SchemaProperty(
            specName: propName,
            schema: propSchema,
            isRequired: requiredList.contains(propName),
            constraints: _constraintsOf(value),
            isReadOnly: _refResolver.declaresFlag(value, 'readOnly'),
            isWriteOnly: _refResolver.declaresFlag(value, 'writeOnly'),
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
      description: raw['description'] as String?,
      properties: properties,
      required: requiredList,
      additionalProperties: additionalProperties,
      isNullable: isNullable,
    );
  }

  /// Replaces the inline enum [schema] of property [propName] of [ownerName]
  /// with a named one, `<Owner><Property>`, and registers it in [hoistedEnums].
  ///
  /// Looks through arrays (`type: array, items: {enum: [...]}`). Named schemas
  /// are returned untouched: they are shared component instances, not inline
  /// declarations.
  SchemaObject _hoistInlineEnums(
    SchemaObject schema,
    String ownerName,
    String propName,
  ) {
    if (schema.name != null) return schema;
    switch (schema) {
      case EnumSchema():
        final key = '$ownerName.$propName';
        return _hoistedByKey[key] ??= _registerHoisted(
          schema,
          '${toPascalCase(ownerName)}${toPascalCase(propName)}',
        );
      case ArraySchema(:final items):
        final hoisted = _hoistInlineEnums(items, ownerName, propName);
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

  /// Names [schema] after [base], suffixed with a counter while the name is
  /// taken, and records it in [_hoisted].
  EnumSchema _registerHoisted(EnumSchema schema, String base) {
    var candidate = base;
    var counter = 2;
    while (_takenClassNames.contains(toPascalCase(candidate))) {
      candidate = '$base$counter';
      counter++;
    }
    _takenClassNames.add(toPascalCase(candidate));
    final named = EnumSchema(
      name: candidate,
      description: schema.description,
      isNullable: schema.isNullable,
      enumType: schema.enumType,
      values: schema.values,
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

    if (!hasTypeNull) {
      // Type array without null (unusual but valid) — use first type
      return (typeArray.isNotEmpty ? typeArray.first as String? : null, false);
    }

    final nonNullTypes = typeArray.where((t) => t != 'null').toList();
    final effective =
        nonNullTypes.length == 1
            ? nonNullTypes.first as String?
            : (nonNullTypes.isEmpty ? null : 'object');
    return (effective, true);
  }
}

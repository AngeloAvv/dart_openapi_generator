import 'package:code_builder/code_builder.dart';

import '../date_time_converter.dart';
import '../layout/model_layout.dart';
import '../layout/one_of_plan.dart';
import '../model/all_of_flattening.dart';
import '../model/openapi_parse_exception.dart';
import '../model/schema_object.dart';
import '../model/spec_document.dart';
import '../model_class_modifier.dart';
import '../name_registry/keyword_escaper.dart';
import '../name_registry/name_registry.dart';
import '../parser/operation_naming.dart';
import 'code_builder_emitter.dart';
import 'code_builder_helpers.dart';
import 'dio_prefix.dart';
import 'strong_scalars.dart';

/// Converts a [SpecDocument]'s schemas into a map of filename → Dart source.
///
/// Each entry in [SpecDocument.schemas] produces one file under the `models/`
/// prefix. The returned map is written to disk by [FileWriter].
///
/// Key format: `'models/<snake_case_name>.dart'`
///
/// Usage:
/// ```dart
/// final generator = ModelGenerator(registry, layout, DateTimeConverter.iso8601);
/// final files = generator.generate(document);
/// ```
final class ModelGenerator {
  final NameRegistry _registry;
  final DateTimeConverter _dateTimeConverter;
  final ModelClassModifier _modelClassModifier;
  final StrongScalars _scalars;

  /// Components reached from the values of an inline map. Their JSON was kept
  /// raw before those maps were typed, so they hold on to what a plain model
  /// drops or rounds: undeclared keys, and numbers a `double` cannot represent.
  Set<String> _inlineMapValueModels = {};

  /// Components emitted as a `List` typedef, aliases included: a cyclic
  /// reference to one has no `fromJson` and `toJson` to call.
  Set<String> _arrayComponents = {};

  /// Components that accept `null`, which a cyclic reference to one does not
  /// carry.
  Set<String> _nullableComponents = {};

  /// File-level codecs the file being generated calls.
  bool _needsMapFromJson = false;
  bool _needsIntFromJson = false;
  bool _needsDecimalToJson = false;

  /// Optional warning sink for enum value sanitization and other advisory
  /// messages. Callers should route this to `log.warning` in the builder context.
  final void Function(String)? onWarning;

  /// Where each schema is declared. Built once per document by the caller,
  /// like [NameRegistry].
  final ModelLayout _layout;

  ModelGenerator(
    this._registry,
    this._layout,
    this._dateTimeConverter, {
    ModelClassModifier modelClassModifier = ModelClassModifier.final$,
    StrongScalars? strongScalars,
    this.onWarning,
  }) : _modelClassModifier = modelClassModifier,
       _scalars = strongScalars ?? StrongScalars();

  ClassModifier? get _classModifier => switch (_modelClassModifier) {
    ModelClassModifier.final$ => ClassModifier.final$,
    ModelClassModifier.none => null,
  };

  /// The component schemas of the document being generated.
  late Map<String, SchemaObject> _schemas;

  /// Generates one Dart source file per model file in [document].
  ///
  /// Most schemas get a file of their own. `oneOf` wrappers and the component
  /// schemas they reference through `$ref` share a file — see [ModelLayout] —
  /// because Dart only lets a `sealed` type be implemented from inside its own
  /// library. Sharing the library is what keeps the wrapper exhaustive while
  /// the branches stay standalone, reusable classes.
  ///
  /// Returns `Map<String, String>` where keys are `'models/<name>.dart'`
  /// and values are formatted Dart source strings.
  Map<String, String> generate(SpecDocument document) {
    _schemas = document.schemas;
    _arrayComponents = {
      for (final entry in document.schemas.entries)
        if (isArrayComponent(entry.value, document.schemas)) entry.key,
    };
    _nullableComponents = {
      for (final entry in document.schemas.entries)
        if (isNullableThroughAliases(entry.value, document.schemas)) entry.key,
    };
    _inlineMapValueModels = _layout.inlineMapValueModels;
    final multipartBodies = multipartBodySchemaNames(document);
    _warnSharedMultipartModels(document, multipartBodies);
    // Names of the `allOf` component schemas: the only compositions that get
    // a model, and so a warning, of their own. A name alone is not enough: an
    // inline wrapper around a `$ref` takes the name of its target.
    final compositions = <String>{
      for (final e in document.schemas.entries)
        if (e.value is AllOfSchema) e.key,
    };
    final result = <String, String>{};
    for (final file in _layout.files) {
      final body = <Spec>[];
      final imports = <String>{};
      _scalars.reset();
      _needsMapFromJson = false;
      _needsIntFromJson = false;
      _needsDecimalToJson = false;
      var needsUndefined = false;
      var needsListEquals = false;
      var needsMapEquals = false;
      var needsDeepEquals = false;

      for (final specName in _layout.membersOf(file)) {
        // Non-null: the layout is built from `document.schemas`, so every
        // member name it lists is a key of that map.
        final schema = document.schemas[specName]!;
        final specs = _specsFor(
          specName,
          schema,
          file,
          _layout.unionsImplementedBy(specName),
          multipartBody: multipartBodies.contains(specName),
          compositions: compositions,
        );
        body.addAll(specs.body);
        imports.addAll(specs.imports);
        needsUndefined = needsUndefined || specs.needsUndefined;
        needsListEquals = needsListEquals || specs.needsListEquals;
        needsMapEquals = needsMapEquals || specs.needsMapEquals;
        needsDeepEquals = needsDeepEquals || specs.needsDeepEquals;
      }
      if (body.isEmpty) continue;
      imports.addAll(_scalars.usedImports);

      result['models/$file'] = emitLibrary(
        Library((lib) {
          // Package imports (`package:dio`, for a multipart body's files)
          // come before the relative ones.
          final sorted =
              imports.toList()..sort(
                (a, b) =>
                    a.startsWith('package:') == b.startsWith('package:')
                        ? a.compareTo(b)
                        : a.startsWith('package:')
                        ? -1
                        : 1,
              );
          for (final imp in sorted) {
            lib.directives.add(
              imp == kDioImport ? dioImportDirective() : Directive.import(imp),
            );
          }
          if (needsUndefined) {
            lib.body.add(_undefinedSentinelClass);
            lib.body.add(_undefinedSentinelField);
          }
          if (needsListEquals) lib.body.add(_listEqualsMethod());
          if (needsMapEquals) lib.body.add(_mapEqualsMethod());
          if (needsDeepEquals) {
            lib.body.add(_deepEqualsMethod());
            lib.body.add(_deepHashMethod());
          }
          if (_needsMapFromJson) lib.body.add(_mapFromJsonMethod());
          if (_needsIntFromJson) lib.body.add(intFromJsonMethod());
          if (_needsDecimalToJson) lib.body.add(_decimalToJsonMethod());
          lib.body.addAll(body);
        }),
      );
    }
    return result;
  }

  /// Warns about every model of [multipartBodies] with files that is also
  /// used outside multipart bodies: its `MultipartFile` fields cannot be
  /// encoded to, nor decoded from, JSON.
  void _warnSharedMultipartModels(
    SpecDocument document,
    Set<String> multipartBodies,
  ) {
    bool hasFiles(SchemaObject? schema, Set<SchemaObject> visited) {
      if (schema == null || !visited.add(schema)) return false;
      return switch (schema) {
        ObjectSchema(:final properties) => properties.any(
          (p) => isBinarySchema(p.schema),
        ),
        AllOfSchema(:final schemas) => schemas.any((s) => hasFiles(s, visited)),
        _ => false,
      };
    }

    final withFiles = {
      for (final name in multipartBodies)
        if (hasFiles(document.schemas[name], Set<SchemaObject>.identity()))
          name,
    };
    final uses = nonMultipartUses(document.operations, withFiles);
    for (final name in uses.keys.toList()..sort()) {
      onWarning?.call(
        'Model "$name" is sent as a multipart/form-data body, so its binary '
        'properties are MultipartFile fields; it is also used outside '
        'multipart bodies by ${uses[name]!.join(', ')}, where those fields '
        'cannot be encoded to or decoded from JSON. Declare a separate schema '
        'for the multipart body.',
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Top-level dispatch
  // ---------------------------------------------------------------------------

  /// [multipartBody] is true for a model sent as a `multipart/form-data`
  /// body: its binary properties become `MultipartFile`s.
  _SchemaSpecs _specsFor(
    String specName,
    SchemaObject schema,
    String selfFile,
    List<String> implementsClauses, {
    bool multipartBody = false,
    Set<String>? compositions,
  }) {
    // _CyclicRefSchema is private to schema_object.dart; use isCyclicRef() to
    // detect it before entering the switch. A top-level cyclic-ref sentinel
    // means the schema IS the cycle root — skip emission but warn the user.
    if (isCyclicRef(schema)) {
      final targetName = cyclicRefTargetName(schema);
      onWarning?.call(
        'Cyclic reference detected for type "$targetName" — skipping top-level '
        'file emission for "$specName". The type will be referenced as a late field.',
      );
      return const _SchemaSpecs();
    }
    return _documented(
      specName,
      schema,
      _specsForSchema(
        specName,
        schema,
        selfFile,
        implementsClauses,
        multipartBody: multipartBody,
        compositions: compositions,
      ),
    );
  }

  /// [specs] with the `description` (or `title`) of [schema] as the doc
  /// comment of the class, enum or typedef declared for [specName].
  _SchemaSpecs _documented(
    String specName,
    SchemaObject schema,
    _SchemaSpecs specs,
  ) {
    final description = schema.description?.trim();
    if (description == null || description.isEmpty) return specs;
    final className = _registry.dartClassName(specName);
    final doc = docLines(description);
    final body = <Spec>[
      for (final spec in specs.body)
        switch (spec) {
          Class(:final name) when name == className => spec.rebuild(
            (c) => c.docs.replace([
              ...doc,
              if (spec.docs.isNotEmpty) '///',
              ...spec.docs,
            ]),
          ),
          Enum(:final name) when name == className => spec.rebuild(
            (e) => e.docs.replace([...doc, ...spec.docs]),
          ),
          TypeDef(:final name) when name == className => spec.rebuild(
            (t) => t.docs.replace([...doc, ...spec.docs]),
          ),
          _ => spec,
        },
    ];
    return _SchemaSpecs(
      body: body,
      imports: specs.imports,
      needsUndefined: specs.needsUndefined,
      needsListEquals: specs.needsListEquals,
      needsMapEquals: specs.needsMapEquals,
      needsDeepEquals: specs.needsDeepEquals,
    );
  }

  /// [spec] with the `description` of [schema], when it has one, ahead of
  /// its own doc comment.
  Class _withDescription(Class spec, SchemaObject schema) {
    final description = schema.description?.trim();
    if (description == null || description.isEmpty) return spec;
    return spec.rebuild(
      (c) => c.docs.replace([
        ...docLines(description),
        if (spec.docs.isNotEmpty) '///',
        ...spec.docs,
      ]),
    );
  }

  _SchemaSpecs _specsForSchema(
    String specName,
    SchemaObject schema,
    String selfFile,
    List<String> implementsClauses, {
    bool multipartBody = false,
    Set<String>? compositions,
  }) {
    return switch (schema) {
      ObjectSchema() => _objectSpecs(
        specName,
        schema,
        selfFile,
        implementsClauses: implementsClauses,
        multipartBody: multipartBody,
      ),
      EnumSchema() => _enumSpecs(specName, schema),
      PrimitiveSchema() => _primitiveSpecs(specName, schema),
      ArraySchema() => _arraySpecs(specName, schema, selfFile),
      AllOfSchema() when isUntypedSchema(schema) => _anySpecs(specName),
      AllOfSchema() => _allOfSpecs(
        specName,
        schema,
        selfFile,
        implementsClauses: implementsClauses,
        multipartBody: multipartBody,
        compositions: compositions,
      ),
      OneOfSchema() => _oneOfSpecs(
        specName,
        schema,
        selfFile,
        implementsClauses: implementsClauses,
      ),
      NullSchema() => const _SchemaSpecs(), // top-level null schema: skip
      AnySchema() => _anySpecs(specName),
      // Unreachable: _CyclicRefSchema is caught above by isCyclicRef() guard.
      _ => const _SchemaSpecs(),
    };
  }

  // ---------------------------------------------------------------------------
  // ObjectSchema emission
  // ---------------------------------------------------------------------------

  /// Collects import paths for all schema types referenced in [props].
  ///
  /// Returns a sorted list of relative import strings of the form
  /// `'<snake_name>.dart'` (relative to the `models/` directory),
  /// excluding [selfFile] (to avoid self-imports).
  ///
  /// [selfFile] is the file being generated, e.g. `'user.dart'`. Target files
  /// come from [ModelLayout], never from the class name — a clustered schema
  /// does not live in the file its own name would suggest.
  List<String> _collectImportsForProps(
    String selfFile,
    List<_ResolvedProp> props,
  ) {
    final imports = <String>{};
    for (final p in props) {
      if (p.isCyclic) {
        final targetSpecName = p.cyclicTargetSpecName;
        if (targetSpecName != null) {
          _addImportForName(selfFile, targetSpecName, imports);
        }
        continue;
      }
      final schema = p.schema;
      if (schema == null) continue;
      _addImportForSchema(selfFile, schema, imports);
    }
    return imports.toList()..sort();
  }

  /// Recursively collects import paths for a [schema] reference.
  ///
  /// [selfFile] is the snake_case filename of the file being generated
  /// (e.g. 'user.dart') — used to skip self-imports.
  void _addImportForSchema(
    String selfFile,
    SchemaObject schema,
    Set<String> imports,
  ) {
    if (_isCyclicArrayRef(schema)) return;
    if (isCyclicRef(schema)) {
      _addImportForName(selfFile, cyclicRefTargetName(schema), imports);
      return;
    }
    if (aliasTarget(schema) case final ArraySchema array) {
      _addImportForSchema(selfFile, array.items, imports);
      if (schema is ArraySchema || _hasTypedMapArrayItems(array)) return;
    }
    if (schema case ObjectSchema(
      name: null,
      properties: [],
      additionalProperties: final SchemaObject value,
    )) {
      _addImportForSchema(selfFile, value, imports);
      return;
    }
    // An untyped alias is a typedef of `Object?`: nothing to import.
    if (isUntypedSchema(schema)) return;
    final name = switch (schema) {
      EnumSchema() ||
      ObjectSchema() ||
      AllOfSchema() ||
      OneOfSchema() => schema.name,
      _ => null, // primitives and anonymous objects need no import
    };
    if (name != null) {
      _addImportForName(selfFile, name, imports);
      return;
    }
  }

  /// Adds the import for the file declaring [specName], unless that file is
  /// [selfFile] — which is the case for every member of the same cluster.
  void _addImportForName(
    String selfFile,
    String specName,
    Set<String> imports,
  ) {
    final resolved = _layout.resolveFile(specName);
    if (resolved != selfFile) imports.add(resolved);
  }

  _SchemaSpecs _objectSpecs(
    String specName,
    ObjectSchema schema,
    String selfFile, {
    String? extendsClause,
    List<String> implementsClauses = const [],
    bool multipartBody = false,
    bool includeExplicitExtras = true,
  }) {
    final className = _registry.dartClassName(specName);

    // Resolve properties sorted alphabetically by Dart field name
    final resolvedProps = _resolveProperties(
      specName,
      schema,
      multipartBody: multipartBody,
    );

    final hasAdditionalProps =
        schema.additionalProperties != false &&
        ((includeExplicitExtras && schema.additionalProperties != null) ||
            _inlineMapValueModels.contains(specName));

    // Build the additional props entry if needed.
    // Use the sentinel specName '\$additionalProperties' to distinguish the
    // synthetic entry from any real spec property named 'additionalProperties'.
    _ResolvedProp? additionalPropEntry;
    if (hasAdditionalProps) {
      final extras =
          _inlineMapValueModels.contains(specName)
              ? _inlineMapValue(schema)
              : schema.additionalProperties;
      final apType = _additionalPropsType(specName, extras);
      final apSchema = extras is SchemaObject ? extras : null;
      // A real property can resolve to the same Dart name (`additional_properties`
      // → `additionalProperties`): the map then takes a counter, as inline
      // enums do. Its wire key is untouched.
      final taken = {for (final p in resolvedProps) p.fieldName};
      var mapField = 'additionalProperties';
      for (var counter = 2; taken.contains(mapField); counter++) {
        mapField = 'additionalProperties$counter';
      }
      additionalPropEntry = _ResolvedProp(
        specName: r'$additionalProperties',
        fieldName: mapField,
        dartType: apType,
        isNullable: false, // always present (defaults to empty map)
        isRequired: true,
        isListType: false,
        isMapType: true,
        isCyclic: false,
        isCyclicTarget: null,
        cyclicTargetSpecName: null,
        isEnumType: false,
        isPrimitive: false,
        isDateTime: false,
        dateTimeIsTimestamp: false,
        isListOfGenerated: false,
        isMapOfGenerated: apSchema != null && _isGeneratedType(apSchema),
        schema: apSchema,
      );
    }

    // Merge and sort all props alphabetically by fieldName
    final allProps = [
      ...resolvedProps,
      if (additionalPropEntry != null) additionalPropEntry,
    ]..sort((a, b) => a.fieldName.compareTo(b.fieldName));

    final needsUndefined = allProps.any((p) => p.isNullable);

    return _SchemaSpecs(
      body: [
        _buildObjectClass(
          className: className,
          props: allProps,
          inlineMapValue: _inlineMapValueModels.contains(specName),
          isConstEligible: _isConstEligible(
            allProps,
            allowExtras:
                schema.additionalProperties == null ||
                resolvedProps.any((p) => p.specName == 'additionalProperties'),
          ),
          extendsClause: extendsClause,
          implementsClauses: implementsClauses,
        ),
      ],
      imports: {
        ..._collectImportsForProps(selfFile, allProps),
        if (allProps.any((p) => p.isFile)) kDioImport,
      },
      needsUndefined: needsUndefined,
      needsListEquals: allProps.any((p) => p.isListType),
      needsMapEquals: allProps.any((p) => p.isMapType),
    );
  }

  /// The `///` line documenting the validation keywords of a property, or
  /// `null` when it declares none. The keywords are documented, not enforced.
  String? _constraintsDoc(Map<String, Object> constraints) {
    final parts = <String>[];
    for (final MapEntry(:key, :value) in constraints.entries) {
      switch (key) {
        case 'minimum' || 'maximum':
          // OpenAPI 3.0 flags the bound as exclusive with a boolean next to it.
          final exclusive = constraints['exclusive${_capitalize(key)}'] == true;
          parts.add('${exclusive ? 'exclusive ' : ''}$key $value');
        case 'exclusiveMinimum' || 'exclusiveMaximum':
          if (value is num) {
            parts.add('exclusive ${_lowerFirst(key.substring(9))} $value');
          }
        case 'default':
          parts.add('$key `${_escapeLineTerminators('$value')}`');
        case 'multipleOf':
          parts.add('multiple of $value');
        case 'minLength' || 'maxLength':
          parts.add(
            '${key.startsWith('min') ? 'minimum' : 'maximum'} length $value',
          );
        case 'minItems' || 'maxItems':
          parts.add(
            '${key.startsWith('min') ? 'minimum' : 'maximum'} items $value',
          );
        case 'minProperties' || 'maxProperties':
          parts.add(
            '${key.startsWith('min') ? 'minimum' : 'maximum'} properties $value',
          );
        case 'pattern':
          // A line terminator inside the pattern would end the `///` line.
          parts.add('pattern `${_escapeLineTerminators('$value')}`');
        case 'uniqueItems':
          if (value == true) parts.add('unique items');
      }
    }
    if (parts.isEmpty) return null;
    return '/// Constraints: ${parts.join(', ')}.';
  }

  /// The Dart source of the `default` [value] as it would arrive in JSON, so
  /// the decoder of [schema] reads it like a received value. A schema writes a
  /// date-time default as an ISO 8601 string, also when the value travels as a
  /// timestamp.
  String _defaultJsonLiteral(Object? value, SchemaObject? declared) {
    final schema = declared == null ? null : _defaultSchema(value, declared);
    switch (value) {
      case String():
        final literal = dartStringLiteral(value);
        return _dateTimeConverter == DateTimeConverter.timestamp &&
                schema is PrimitiveSchema &&
                schema.primitiveType == 'string' &&
                schema.format == 'date-time'
            ? 'DateTime.parse($literal).millisecondsSinceEpoch'
            : literal;
      case List():
        final items = schema is ArraySchema ? schema.items : null;
        return '<dynamic>[${value.map((v) => _defaultJsonLiteral(v, items)).join(', ')}]';
      case Map():
        final entries = value.entries.map((entry) {
          final key = entry.key.toString();
          final member = _memberSchema(schema, key);
          return '${dartStringLiteral(key)}: ${_defaultJsonLiteral(entry.value, member)}';
        });
        return '<String, dynamic>{${entries.join(', ')}}';
      case double() when value.isNaN:
        return 'double.nan';
      case double() when value == double.infinity:
        return 'double.infinity';
      case double() when value == double.negativeInfinity:
        return 'double.negativeInfinity';
      default:
        return '$value';
    }
  }

  /// The variant holding the date-time default [value] of an undiscriminated
  /// union, built directly: the union decoder would hand its timestamp to any
  /// earlier variant that also takes a number.
  String? _unionDateTimeDefault(Object value, SchemaObject? schema) {
    if (_dateTimeConverter != DateTimeConverter.timestamp ||
        value is! String ||
        schema == null) {
      return null;
    }
    final union = aliasTarget(schema);
    if (union is! OneOfSchema ||
        union.name == null ||
        union.discriminatorPropertyName != null ||
        !_isDateTime(_defaultSchema(value, union))) {
      return null;
    }
    for (final branch in _layout.oneOfPlan.branchesOf(union.name!)) {
      if (branch is ValueBranch && _isDateTime(aliasTarget(branch.schema))) {
        final variant = _registry.dartClassName(branch.specName);
        return '$variant(DateTime.parse(${dartStringLiteral(value)}))';
      }
    }
    return null;
  }

  /// Whether the default [value] holds a date-time that a union nested in it
  /// could read as a plain number once written as a timestamp. Such a default
  /// is not applied: the decoders only take the JSON form.
  bool _isUndecodableDefault(Object? value, SchemaObject? declared) {
    if (_dateTimeConverter != DateTimeConverter.timestamp || declared == null) {
      return false;
    }
    final target = aliasTarget(declared);
    final schema = _defaultSchema(value, target);
    return switch (value) {
      String() =>
        target is OneOfSchema &&
            _isDateTime(schema) &&
            // Only an arm tried before the date-time one can take its number.
            target.variants
                .map(aliasTarget)
                .takeWhile((v) => !_isDateTime(v))
                .any(_takesNumber),
      // No arm is known to be the one decoded: a date-time of any of them
      // would stay in ISO text.
      List() || Map() when schema is OneOfSchema => schema.variants.any(
        (variant) => _holdsDateTime(value, variant),
      ),
      List() => value.any(
        (v) => _isUndecodableDefault(
          v,
          schema is ArraySchema ? schema.items : null,
        ),
      ),
      Map() => value.entries.any(
        (e) => _isUndecodableDefault(
          e.value,
          _memberSchema(schema, e.key.toString()),
        ),
      ),
      _ => false,
    };
  }

  /// Whether [value], read as [declared], has a date-time anywhere in it.
  bool _holdsDateTime(Object? value, SchemaObject? declared) {
    if (declared == null) return false;
    final schema = aliasTarget(declared);
    return switch (value) {
      String() => _isDateTime(schema),
      List() =>
        schema is ArraySchema &&
            value.any((v) => _holdsDateTime(v, schema.items)),
      Map() => value.entries.any(
        (e) => _holdsDateTime(e.value, _memberSchema(schema, e.key.toString())),
      ),
      _ => false,
    };
  }

  /// Whether decoding the default [value] would apply the same default again,
  /// without end: an object that leaves out a property whose default leads back
  /// to it. [expanding] holds the default values being applied: they come from a
  /// finite document, so only a loop meets one of them twice.
  bool _defaultRecurses(
    Object? value,
    SchemaObject? declared,
    Set<Object> expanding, [
    Set<(SchemaObject, Object)>? visited,
  ]) {
    if (declared == null) return false;
    // A value is walked once per schema: the first loop found ends the whole
    // check, so a later visit has nothing to add. This also stops a union that
    // lists itself, and repeats of a shape shared by several arms.
    final walked = visited ?? <(SchemaObject, Object)>{};
    var schema = aliasTarget(declared);
    final seen = <String>{};
    while (isCyclicRef(schema)) {
      final name = cyclicRefTargetName(schema);
      final target = _schemas[name];
      if (target == null || !seen.add(name)) return false;
      schema = aliasTarget(target);
    }
    schema = _defaultSchema(value, schema);
    if (value is List) {
      final items = schema is ArraySchema ? schema.items : null;
      return value.any((v) => _defaultRecurses(v, items, expanding, walked));
    }
    if (value is! Map || !walked.add((schema, value))) return false;
    // The decoder of an unresolved union tries every arm on the value.
    if (schema is OneOfSchema) {
      return schema.variants.any(
        (variant) => _defaultRecurses(value, variant, expanding, walked),
      );
    }
    final properties = switch (schema) {
      ObjectSchema(:final properties) => properties,
      AllOfSchema() => flattenAllOf(schema).properties.values,
      _ => const <SchemaProperty>[],
    };
    for (final entry in value.entries) {
      final member = _memberSchema(schema, entry.key.toString());
      if (_defaultRecurses(entry.value, member, expanding, walked)) return true;
    }
    for (final property in properties) {
      final fallback = property.constraints['default'];
      if (fallback == null ||
          property.isRequired ||
          property.isWriteOnly ||
          value.containsKey(property.specName)) {
        continue;
      }
      if (!expanding.add(fallback)) return true;
      final recurses = _defaultRecurses(
        fallback,
        property.schema,
        expanding,
        walked,
      );
      expanding.remove(fallback);
      if (recurses) return true;
    }
    return false;
  }

  static bool _takesNumber(SchemaObject schema) =>
      isUntypedSchema(schema) ||
      switch (schema) {
        PrimitiveSchema(:final primitiveType) =>
          primitiveType == 'integer' ||
              primitiveType == 'number' ||
              primitiveType == numericPrimitiveType,
        EnumSchema(:final enumType) =>
          enumType == 'integer' || enumType == 'number',
        _ => false,
      };

  static bool _isDateTime(SchemaObject schema) =>
      schema is PrimitiveSchema &&
      schema.primitiveType == 'string' &&
      schema.format == 'date-time';

  /// The schema that reads [value] where [schema] is declared: the target of
  /// an alias, or the one variant of a union that takes this kind of value.
  static SchemaObject _defaultSchema(Object? value, SchemaObject schema) {
    final target = aliasTarget(schema);
    if (target is! OneOfSchema) return target;
    // A discriminated object names its variant, as the decoder reads it.
    if (target.discriminatorPropertyName case final property?
        when value is Map) {
      final wire = value[property]?.toString();
      final name =
          wire == null
              ? target.discriminatorDefaultMapping
              : target.discriminatorMapping == null
              ? wire
              // The decoder sends a value the mapping lacks to the default.
              : target.discriminatorMapping![wire]?.split('/').last ??
                  target.discriminatorDefaultMapping;
      // A tag no variant takes goes to the default, mapping table or not.
      for (final candidate in [name, target.discriminatorDefaultMapping]) {
        for (final variant in target.variants) {
          if (variant.name == candidate) return aliasTarget(variant);
        }
      }
    }
    final variants = [
      for (final variant in target.variants) aliasTarget(variant),
    ];
    final candidates = [
      for (final variant in variants)
        if (switch (value) {
          String() =>
            variant is PrimitiveSchema && variant.primitiveType == 'string' ||
                variant is EnumSchema && variant.enumType == 'string',
          List() => variant is ArraySchema,
          Map() => variant is ObjectSchema || variant is AllOfSchema,
          _ => false,
        })
          variant,
    ];
    if (candidates.length == 1) return candidates.single;
    // A date-time string no enum arm lists can only be a date-time, unless an
    // arm takes any string.
    if (value is String &&
        DateTime.tryParse(value) != null &&
        candidates.every(
          (c) => _isDateTime(c) || c is EnumSchema && !c.values.contains(value),
        )) {
      return candidates.where(_isDateTime).firstOrNull ?? target;
    }
    return target;
  }

  /// The schema of the member [key] of an object of [schema], if it declares
  /// one. A property declared by any `allOf` member wins over the
  /// `additionalProperties`, as in the generated model.
  static SchemaObject? _memberSchema(SchemaObject? schema, String key) {
    final (property, additionalProperties) = switch (schema) {
      ObjectSchema(:final properties, :final additionalProperties) => (
        properties.where((p) => p.specName == key).firstOrNull,
        additionalProperties,
      ),
      AllOfSchema() => () {
        final flat = flattenAllOf(schema);
        return (flat.properties[key], flat.additionalProperties);
      }(),
      _ => (null, null),
    };
    if (property != null) return property.schema;
    return additionalProperties is SchemaObject ? additionalProperties : null;
  }

  static String _escapeLineTerminators(String s) => s
      .replaceAll('\r', r'\r')
      .replaceAll('\n', r'\n')
      .replaceAll('\u2028', r'\u2028')
      .replaceAll('\u2029', r'\u2029');

  static String _capitalize(String s) => s[0].toUpperCase() + s.substring(1);
  static String _lowerFirst(String s) => s[0].toLowerCase() + s.substring(1);

  Class _buildObjectClass({
    required String className,
    required List<_ResolvedProp> props,
    required bool inlineMapValue,
    required bool isConstEligible,
    String? extendsClause,
    List<String> implementsClauses = const [],
  }) {
    return Class((c) {
      c.modifier = _classModifier;
      c.name = className;
      if (extendsClause != null) c.extend = refer(extendsClause);
      for (final iface in implementsClauses) {
        c.implements.add(refer(iface));
      }

      // Fields
      // A field named `deprecated` would shadow the constant of that name.
      final deprecation =
          props.any((p) => p.fieldName == 'deprecated')
              ? "Deprecated('Deprecated in the API specification.')"
              : 'deprecated';
      for (final p in props) {
        c.fields.add(
          Field((f) {
            f.modifier = FieldModifier.final$;
            f.name = p.fieldName;
            if (p.constraints['deprecated'] == true) {
              f.annotations.add(refer(deprecation));
            }
            f.type = refer(p.isNullable ? '${p.dartType}?' : p.dartType);
            final description = p.description;
            if (description != null && description.trim().isNotEmpty) {
              f.docs.addAll(docLines(description.trim()));
            }
            if (p.specName == r'$additionalProperties') {
              f.docs.add(
                '/// Additional properties from the JSON object. Always non-null; defaults to an empty map.',
              );
            }
            final constraintDoc = _constraintsDoc(p.constraints);
            if (constraintDoc != null) {
              f.docs.add(constraintDoc);
            }
          }),
        );
      }

      // Primary constructor
      c.constructors.add(
        Constructor((ctor) {
          if (isConstEligible) ctor.constant = true;
          for (final p in props) {
            ctor.optionalParameters.add(
              Parameter((param) {
                param.name = p.fieldName;
                param.toThis = true;
                param.named = true;
                if (p.specName == r'$additionalProperties') {
                  param.defaultTo = const Code('const {}');
                  return;
                }
                param.required =
                    p.isAny
                        ? p.isRequired && !p.isReadOnly
                        : !p.isNullable || p.isRequiredToBuild;
                // The field is nullable but the parameter is not: the type is
                // spelled out on the initializing formal.
                if (!p.isAny && p.isNullable && p.isRequiredToBuild) {
                  param.type = refer(p.dartType);
                }
              }),
            );
          }
        }),
      );

      // A required writeOnly property is required of the caller but absent from
      // a response, so fromJson and copyWith build through a private
      // constructor whose parameters are the nullable fields themselves.
      if (props.any((p) => p.isRequiredToBuild)) {
        c.constructors.add(
          Constructor((ctor) {
            ctor.name = '_';
            if (isConstEligible) ctor.constant = true;
            for (final p in props) {
              ctor.optionalParameters.add(
                Parameter((param) {
                  param.name = p.fieldName;
                  param.toThis = true;
                  param.named = true;
                  param.required = !p.isNullable;
                }),
              );
            }
          }),
        );
      }

      // fromJson factory
      c.constructors.add(
        _buildFromJsonConstructor(
          className,
          props,
          inlineMapValue: inlineMapValue,
        ),
      );

      // toJson
      c.methods.add(
        _buildToJsonMethod(
          className,
          props,
          inlineMapValue: inlineMapValue,
          isOverride: extendsClause != null || implementsClauses.isNotEmpty,
        ),
      );

      // copyWith
      c.methods.add(_buildCopyWithMethod(className, props));

      // operator ==
      c.methods.add(_buildEqualsMethod(className, props));

      // hashCode
      c.methods.add(_buildHashCodeMethod(props));
    });
  }

  /// The constructor fromJson and copyWith build through.
  String _buildCall(String className, List<_ResolvedProp> props) =>
      props.any((p) => p.isRequiredToBuild) ? '$className._' : className;

  Constructor _buildFromJsonConstructor(
    String className,
    List<_ResolvedProp> props, {
    required bool inlineMapValue,
  }) {
    final argLines = props
        .map((p) {
          if (p.specName == r'$additionalProperties') {
            final extras = _extrasOnly(
              props,
              p,
              'Map<String, dynamic>.from(json)',
            );
            if (p.schema != null) {
              final vfj = _schemaFromJsonExpr(
                p.schema!,
                'v',
                _elementType(className, p.schema!),
                inlineMap: inlineMapValue,
              );
              return "  ${p.fieldName}: $extras.map((k, v) => MapEntry(k, $vfj)),";
            } else {
              return "  ${p.fieldName}: $extras,";
            }
          } else if (p.constraints['default'] case final value?
              when !p.isRequired &&
                  !p.isWriteOnly &&
                  (_unionDateTimeDefault(value, p.schema) != null ||
                      !_isUndecodableDefault(value, p.schema) &&
                          !_defaultRecurses(
                            value,
                            p.schema,
                            Set<Object>.identity()..add(value),
                          ))) {
            final key = dartStringLiteral(p.specName);
            if (_unionDateTimeDefault(value, p.schema) case final direct?) {
              final decode = _fromJsonExpr(p, 'json[$key]', nullable: false);
              return '  ${p.fieldName}: json.containsKey($key) ? (json[$key] == null ? null : $decode) : $direct,';
            }
            final access =
                '(json.containsKey($key) ? json[$key] : ${_defaultJsonLiteral(value, p.schema)})';
            final decode =
                p.isAny ? access : _fromJsonExpr(p, access, nullable: false);
            return '  ${p.fieldName}: $access == null ? null : $decode,';
          } else if (p.isAny) {
            final key = dartStringLiteral(p.specName);
            // A required untyped value may be null, but its key must be
            // there (a writeOnly one is omitted from responses).
            if (p.isRequired && !p.isWriteOnly) {
              return "  ${p.fieldName}: json.containsKey($key)\n      ? json[$key]\n      : (throw ArgumentError.notNull(${dartStringLiteral('$className.${p.specName}')})),";
            }
            return "  ${p.fieldName}: json[$key],";
          } else if (p.isNullable && !p.isRequiredOnDecode) {
            final decode = _fromJsonExpr(
              p,
              "json[${dartStringLiteral(p.specName)}]",
              nullable: false,
            );
            return "  ${p.fieldName}: json[${dartStringLiteral(p.specName)}] == null ? null : $decode,";
          } else {
            final decode = _fromJsonExpr(
              p,
              "json[${dartStringLiteral(p.specName)}]",
              nullable: false,
            );
            // A union with an untyped branch decodes an explicit null: only a
            // missing key is rejected.
            final schema = p.schema;
            if (schema != null && unionAdmitsNull(schema)) {
              final key = dartStringLiteral(p.specName);
              return "  ${p.fieldName}: json.containsKey($key)\n      ? $decode\n      : (throw ArgumentError.notNull(${dartStringLiteral('$className.${p.specName}')})),";
            }
            return "  ${p.fieldName}: json[${dartStringLiteral(p.specName)}] == null\n      ? (throw ArgumentError.notNull(${dartStringLiteral('$className.${p.specName}')}))\n      : $decode,";
          }
        })
        .join('\n');
    return Constructor((ctor) {
      ctor.factory = true;
      ctor.name = 'fromJson';
      ctor.lambda = true;
      ctor.requiredParameters.add(
        Parameter((p) {
          p.name = 'json';
          p.type = refer('Map<String, dynamic>');
        }),
      );
      ctor.body = Code('${_buildCall(className, props)}(\n$argLines\n)');
    });
  }

  String _extrasOnly(List<_ResolvedProp> props, _ResolvedProp p, String copy) {
    final keys = props
        .where((prop) => prop != p)
        .map((prop) => dartStringLiteral(prop.specName))
        .join(', ');
    return keys.isEmpty
        ? copy
        : "($copy..removeWhere((k, _) => const <String>{$keys}.contains(k)))";
  }

  Method _buildToJsonMethod(
    String className,
    List<_ResolvedProp> props, {
    required bool isOverride,
    required bool inlineMapValue,
  }) {
    final entryLines = props
        .where((p) => !p.isReadOnly)
        .map((p) {
          if (p.specName == r'$additionalProperties') {
            final extras =
                props.length == 1
                    ? p.fieldName
                    : _extrasOnly(props, p, '${p.dartType}.of(${p.fieldName})');
            final value = p.schema;
            if (value != null && _isGeneratedType(value)) {
              final v = value.isNullable ? 'v?' : 'v';
              return "  ...$extras.map((k, v) => MapEntry(k, $v.toJson())),";
            }
            if (value != null) {
              final v = value.isNullable ? 'v?' : 'v';
              final encode = _wireItemToJson(
                value,
                v,
                1,
                inlineMap: inlineMapValue,
              );
              if (encode != null) {
                return "  ...$extras.map((k, v) => MapEntry(k, $encode)),";
              }
            }
            return "  ...$extras,";
          } else if (p.isAny) {
            return p.isRequired && !p.isReadOnly
                ? "  ${dartStringLiteral(p.specName)}: ${p.fieldName},"
                : "  if (${p.fieldName} != null) ${dartStringLiteral(p.specName)}: ${p.fieldName},";
          } else if (p.isNullable) {
            final encode = _toJsonExpr(p);
            return "  if (${p.fieldName} != null) ${dartStringLiteral(p.specName)}: $encode,";
          } else {
            final encode = _toJsonExpr(p);
            return "  ${dartStringLiteral(p.specName)}: $encode,";
          }
        })
        .join('\n');
    return Method((m) {
      if (isOverride) m.annotations.add(refer('override'));
      m.name = 'toJson';
      m.returns = refer('Map<String, dynamic>');
      m.lambda = true;
      m.body = Code('{\n$entryLines\n}');
    });
  }

  Method _buildCopyWithMethod(String className, List<_ResolvedProp> props) {
    final argLines = props
        .map((p) {
          if (p.isNullable) {
            return "  ${p.fieldName}: identical(${p.fieldName}, _undefined) ? this.${p.fieldName} : ${p.fieldName} as ${p.dartType}?,";
          } else {
            return "  ${p.fieldName}: ${p.fieldName} ?? this.${p.fieldName},";
          }
        })
        .join('\n');
    return Method((m) {
      m.name = 'copyWith';
      m.returns = refer(className);
      for (final p in props) {
        m.optionalParameters.add(
          Parameter((param) {
            param.name = p.fieldName;
            param.named = true;
            if (p.isNullable) {
              param.type = refer('Object?');
              param.defaultTo = Code('_undefined');
            } else {
              param.type = refer('${p.dartType}?');
            }
          }),
        );
      }
      m.lambda = true;
      m.body = Code('${_buildCall(className, props)}(\n$argLines\n)');
    });
  }

  Method _buildEqualsMethod(String className, List<_ResolvedProp> props) {
    final condLines =
        props.isEmpty
            ? 'other is $className'
            : [
              'other is $className &&',
              ...props.indexed.map((iv) {
                final p = iv.$2;
                final isLast = iv.$1 == props.length - 1;
                final suffix = isLast ? '' : ' &&';
                if (p.isListType) {
                  return '    _listEquals(${p.fieldName}, other.${p.fieldName})$suffix';
                } else if (p.isMapType) {
                  return '    _mapEquals(${p.fieldName}, other.${p.fieldName})$suffix';
                } else {
                  return '    ${p.fieldName} == other.${p.fieldName}$suffix';
                }
              }),
            ].join('\n');
    return Method((m) {
      m.annotations.add(refer('override'));
      m.name = 'operator ==';
      m.returns = refer('bool');
      m.requiredParameters.add(
        Parameter((p) {
          p.name = 'other';
          p.type = refer('Object');
        }),
      );
      m.lambda = true;
      m.body = Code('identical(this, other) ||\n    $condLines');
    });
  }

  Method _buildHashCodeMethod(List<_ResolvedProp> props) {
    return Method((m) {
      m.annotations.add(refer('override'));
      m.name = 'hashCode';
      m.type = MethodType.getter;
      m.returns = refer('int');
      m.lambda = true;
      if (props.isEmpty) {
        m.body = Code('runtimeType.hashCode');
      } else if (props.length == 1) {
        final p = props.first;
        if (p.isListType || p.isMapType) {
          final expr =
              p.isListType
                  ? (p.isNullable ? '${p.fieldName} ?? []' : p.fieldName)
                  : (p.isNullable
                      ? '(${p.fieldName} ?? {}).entries.map((e) => Object.hash(e.key, e.value))'
                      : '${p.fieldName}.entries.map((e) => Object.hash(e.key, e.value))');
          final hash = p.isMapType ? 'hashAllUnordered' : 'hashAll';
          m.body = Code('Object.$hash($expr)');
        } else {
          m.body = Code('${p.fieldName}.hashCode');
        }
      } else {
        final hashLines = <String>[];
        for (final p in props) {
          if (p.isListType) {
            final v = p.isNullable ? '${p.fieldName} ?? []' : p.fieldName;
            hashLines.add('  Object.hashAll($v),');
          } else if (p.isMapType) {
            final v =
                p.isNullable
                    ? '(${p.fieldName} ?? {}).entries.map((e) => Object.hash(e.key, e.value))'
                    : '${p.fieldName}.entries.map((e) => Object.hash(e.key, e.value))';
            hashLines.add('  Object.hashAllUnordered($v),');
          } else {
            hashLines.add('  ${p.fieldName},');
          }
        }
        // Object.hash accepts at most 20 positional arguments; fall back to
        // Object.hashAll when props exceed that limit.
        if (hashLines.length <= 20) {
          m.body = Code('Object.hash(\n${hashLines.join('\n')}\n)');
        } else {
          final listItems = hashLines
              .map((l) => l.trimRight().replaceAll(RegExp(r',$'), ''))
              .join(',\n');
          m.body = Code('Object.hashAll([\n$listItems,\n])');
        }
      }
    });
  }

  // ---------------------------------------------------------------------------
  // EnumSchema emission
  // ---------------------------------------------------------------------------

  _SchemaSpecs _enumSpecs(String specName, EnumSchema schema) {
    final className = _registry.dartClassName(specName);

    // Sanitize every value; two wire values that sanitize to the same
    // identifier (`in-progress`, `in_progress`) keep the first one's and give
    // the later ones a numeric suffix, in spec order.
    final taken = <String>{};
    final sanitized = [
      for (final wireValue in schema.values)
        (
          wire: wireValue.toString(),
          dart: _sanitizeEnumIdentifier(wireValue.toString()),
        ),
    ];
    for (final e in sanitized) {
      taken.add(e.dart);
    }
    final entries = <({String wire, String dart})>[];
    final claimed = <String>{};
    for (final e in sanitized) {
      var dart = e.dart;
      if (!claimed.add(dart)) {
        var n = 1;
        do {
          n++;
          dart = '${e.dart}$n';
        } while (taken.contains(dart) || !claimed.add(dart));
      }
      if (dart != e.wire) {
        onWarning?.call(
          'Enum value sanitized: "${e.wire}" \u2192 "$dart" in $specName',
        );
      }
      entries.add((wire: e.wire, dart: dart));
    }
    // Sorted alphabetically by Dart identifier.
    entries.sort((a, b) => a.dart.compareTo(b.dart));

    // Determine fromJson/toJson parameter type
    final jsonType = _enumWireType(schema, specName: specName);

    return _SchemaSpecs(
      body: [
        Enum((e) {
          e.name = className;
          for (final entry in entries) {
            e.values.add(EnumValue((v) => v.name = entry.dart));
          }
          e.methods.add(
            Method((m) {
              m.static = true;
              m.name = 'fromJson';
              m.returns = refer(className);
              m.requiredParameters.add(
                Parameter((p) {
                  p.name = 'v';
                  p.type = refer(jsonType);
                }),
              );
              m.lambda = true;
              m.body =
                  returnSwitch(
                    refer('v'),
                    cases: entries.map(
                      (entry) => (
                        _wireToLiteral(entry.wire, jsonType),
                        refer('$className.${entry.dart}'),
                      ),
                    ),
                    otherwise: CodeExpression(
                      Code(
                        "throw ArgumentError('Unknown $className value: \$v')",
                      ),
                    ),
                  ).code;
            }),
          );
          e.methods.add(
            Method((m) {
              m.name = 'toJson';
              m.returns = refer(jsonType);
              m.lambda = true;
              m.body =
                  returnSwitch(
                    refer('this'),
                    cases: entries.map(
                      (entry) => (
                        refer('$className.${entry.dart}'),
                        _wireToLiteral(entry.wire, jsonType),
                      ),
                    ),
                  ).code;
            }),
          );
        }),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // PrimitiveSchema emission (typedef)
  // ---------------------------------------------------------------------------

  _SchemaSpecs _primitiveSpecs(String specName, PrimitiveSchema schema) {
    final className = _registry.dartClassName(specName);
    final dartType = _primitiveType(schema.primitiveType, schema.format);
    return _SchemaSpecs(
      body: [
        TypeDef((t) {
          t.name = className;
          t.definition = refer(dartType);
        }),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // AnySchema emission (typedef)
  // ---------------------------------------------------------------------------

  _SchemaSpecs _anySpecs(String specName) => _SchemaSpecs(
    body: [
      TypeDef((t) {
        t.name = _registry.dartClassName(specName);
        t.definition = refer('Object?');
      }),
    ],
  );

  // ---------------------------------------------------------------------------
  // ArraySchema emission (typedef)
  // ---------------------------------------------------------------------------

  _SchemaSpecs _arraySpecs(
    String specName,
    ArraySchema schema,
    String selfFile,
  ) {
    final className = _registry.dartClassName(specName);
    final imports = <String>{};

    // Response arrays decode anonymous objects as wire maps. Keep their
    // component typedefs compatible with that representation.
    String responseItemType(SchemaObject item) {
      final String type;
      if (aliasTarget(item) case ArraySchema(:final items)) {
        type = 'List<${responseItemType(items)}>';
        return item.isNullable ? '$type?' : type;
      }
      switch (item) {
        case ObjectSchema(name: null):
          type = 'Map<String, dynamic>';
        default:
          _addImportForSchema(selfFile, item, imports);
          return _elementType(specName, item);
      }
      return item.isNullable ? '$type?' : type;
    }

    final itemType = responseItemType(schema.items);
    return _SchemaSpecs(
      body: [
        TypeDef((t) {
          t.name = className;
          t.definition = refer('List<$itemType>');
        }),
      ],
      imports: imports,
    );
  }

  // ---------------------------------------------------------------------------
  // AllOfSchema emission (flat merge)
  // ---------------------------------------------------------------------------

  _SchemaSpecs _allOfSpecs(
    String specName,
    AllOfSchema schema,
    String selfFile, {
    List<String> implementsClauses = const [],
    bool multipartBody = false,
    Set<String>? compositions,
  }) {
    final flat = flattenAllOf(
      schema,
      hasOwnModel:
          compositions == null ? null : (c) => compositions.contains(c.name),
    );
    for (final name in flat.conflicts) {
      onWarning?.call(
        'allOf merge conflict: property "$name" in "$specName" '
        'has conflicting types across members. Using first occurrence.',
      );
    }
    // A lone direct member that is a named enum or primitive alias is a
    // wrapper, not a composition: its own model reports it. A named array
    // alias generates no field here, so it is always reported. An inline
    // member (no name) or a member of an inline nested composition has no
    // model of its own to report it, so it is always reported here.
    for (final entry in flat.reportable) {
      final member = entry.member;
      if (schema.schemas.length == 1 &&
          entry.direct &&
          member.name != null &&
          member is! OneOfSchema &&
          member is! ArraySchema) {
        continue;
      }
      onWarning?.call(
        'allOf member of "$specName" is ${_memberKind(member)}, which cannot '
        'be merged into an object: its properties are not part of the '
        'generated class.',
      );
    }

    final mergedProps =
        flat.properties.values
            .map(
              (p) => SchemaProperty(
                specName: p.specName,
                schema: p.schema,
                isRequired: flat.required.contains(p.specName),
                constraints: p.constraints,
                isReadOnly: p.isReadOnly,
                isWriteOnly: p.isWriteOnly,
                description: p.description,
              ),
            )
            .toList();

    final syntheticSchema = ObjectSchema(
      name: schema.name,
      description: schema.description,
      isNullable: schema.isNullable,
      properties: mergedProps,
      required: flat.required.toList(),
      additionalProperties: flat.additionalProperties,
    );

    return _objectSpecs(
      specName,
      syntheticSchema,
      selfFile,
      implementsClauses: implementsClauses,
      multipartBody: multipartBody,
    );
  }

  static String _memberKind(SchemaObject member) => switch (member) {
    OneOfSchema(isAnyOf: true) => 'an anyOf',
    OneOfSchema() => 'a oneOf',
    ArraySchema() => 'an array',
    EnumSchema() => 'an enum',
    PrimitiveSchema() => 'a primitive',
    _ => 'not an object',
  };

  // ---------------------------------------------------------------------------
  // OneOfSchema emission (sealed class)
  // ---------------------------------------------------------------------------

  _SchemaSpecs _oneOfSpecs(
    String specName,
    OneOfSchema schema,
    String selfFile, {
    List<String> implementsClauses = const [],
  }) {
    final className = _registry.dartClassName(specName);
    final imports = <String>{};
    final body = <Spec>[];
    var needsUndefined = false;
    var needsListEquals = false;
    var needsMapEquals = false;
    var needsDeepEquals = false;

    // Branches were classified once, for the whole document, by [OneOfPlan]:
    //  - [ReusedRefBranch]    a $ref to a class-shaped component: reused, and
    //                         never redeclared here;
    //  - [InlineObjectBranch] an anonymous inline object: emitted as a
    //                         subclass in this file;
    //  - [ValueBranch]        anything else (array, primitive, enum): emitted
    //                         as a class holding the decoded value, since
    //                         those types cannot implement the wrapper;
    //  - [SkippedBranch]      a $ref cycle or an unresolvable target: dropped
    //                         with an advisory warning.
    final arms = <_OneOfArm>[];
    final inlineVariants = <({String specName, ObjectSchema schema})>[];
    final valueVariants = <({String specName, SchemaObject schema})>[];

    for (final branch in _layout.oneOfPlan.branchesOf(specName)) {
      switch (branch) {
        case SkippedBranch():
          onWarning?.call(branch.reason);
        case ReusedRefBranch():
          _addImportForName(selfFile, branch.specName, imports);
          final shape = _schemaShape(branch.schema);
          arms.add((
            specName: branch.specName,
            className: _registry.dartClassName(branch.specName),
            isMapShaped: true,
            requiredCount: shape.required,
            propertyCount: shape.total,
          ));
        case InlineObjectBranch():
          inlineVariants.add((
            specName: branch.specName,
            schema: branch.schema,
          ));
          final shape = _schemaShape(branch.schema);
          arms.add((
            specName: branch.specName,
            className: _registry.dartClassName(branch.specName),
            isMapShaped: true,
            requiredCount: shape.required,
            propertyCount: shape.total,
          ));
        case ValueBranch():
          valueVariants.add((specName: branch.specName, schema: branch.schema));
          arms.add((
            specName: branch.specName,
            className: _registry.dartClassName(branch.specName),
            isMapShaped: false,
            requiredCount: 0,
            propertyCount: 0,
          ));
      }
    }

    if (arms.isEmpty) {
      onWarning?.call(
        '${schema.keyword} "$specName" has no usable variant; '
        'emitting an empty sealed class.',
      );
    }

    // A union with a non-object branch cannot promise a JSON object, so its
    // toJson/fromJson widen to Object?. Unions of objects keep the narrower
    // Map<String, dynamic> signature.
    final isPolymorphic = _layout.oneOfPlan.isPolymorphic(specName);

    // Discriminator mapping: wire value → variant spec name.
    // Lenient unions (build.yaml `unknown_discriminator` / `lenient_unions`)
    // decode a value the mapping does not know into `Unknown<Name>`.
    final unknownSpecName = _layout.oneOfPlan.unknownVariantOf(specName);
    final unknownClassName =
        unknownSpecName == null
            ? null
            : _registry.dartClassName(unknownSpecName);

    final Map<String, String> wireToVariantSpec;
    if (schema.discriminatorMapping != null) {
      wireToVariantSpec = {
        for (final e in schema.discriminatorMapping!.entries)
          e.key: e.value.split('/').last,
      };
    } else {
      wireToVariantSpec = {for (final a in arms) a.specName: a.specName};
    }

    body.add(
      Class((c) {
        c.sealed = true;
        c.name = className;
        if (schema.discriminatorPropertyName == null && arms.isNotEmpty) {
          c.docs.addAll([
            '/// A `${schema.keyword}` union with no `discriminator`.',
            '///',
            '/// [$className.fromJson] guesses the variant from the shape of the',
            '/// payload; read its documentation before relying on the result.',
          ]);
        }
        for (final iface in implementsClauses) {
          c.implements.add(refer(iface));
        }
        c.constructors.add(Constructor((ctor) => ctor.constant = true));
        c.constructors.add(
          _buildSealedFromJson(
            specName,
            className,
            schema.discriminatorPropertyName,
            wireToVariantSpec,
            arms,
            isPolymorphic: isPolymorphic,
            unknownClassName: unknownClassName,
            defaultSpecName: schema.discriminatorDefaultMapping,
          ),
        );
        c.methods.add(
          Method((m) {
            m.name = 'toJson';
            m.returns = refer(
              isPolymorphic ? 'Object?' : 'Map<String, dynamic>',
            );
            // no body = abstract method
          }),
        );
      }),
    );

    for (final v in inlineVariants) {
      final specs = _objectSpecs(
        v.specName,
        v.schema,
        selfFile,
        extendsClause: className,
        includeExplicitExtras: false,
      );
      body.addAll(
        specs.body.map((spec) => _withDescription(spec as Class, v.schema)),
      );
      imports.addAll(specs.imports);
      needsUndefined = needsUndefined || specs.needsUndefined;
      needsListEquals = needsListEquals || specs.needsListEquals;
      needsMapEquals = needsMapEquals || specs.needsMapEquals;
    }

    // Value-holding variants for branches that cannot implement the wrapper.
    for (final v in valueVariants) {
      final valueProp = _resolveValueProp(specName, v.schema);
      if (valueProp.isListType) needsListEquals = true;
      _addImportForSchema(selfFile, v.schema, imports);
      body.add(
        _withDescription(
          _buildValueVariantClass(
            className: _registry.dartClassName(v.specName),
            wrapperClassName: className,
            valueProp: valueProp,
            isPolymorphic: isPolymorphic,
          ),
          v.schema,
        ),
      );
    }

    if (unknownClassName != null) {
      needsDeepEquals = true;
      body.add(
        _buildUnknownVariantClass(
          className: unknownClassName,
          wrapperClassName: className,
          discriminatorPropertyName: schema.discriminatorPropertyName!,
          isPolymorphic: isPolymorphic,
        ),
      );
    }

    return _SchemaSpecs(
      body: body,
      imports: imports,
      needsUndefined: needsUndefined,
      needsListEquals: needsListEquals,
      needsMapEquals: needsMapEquals,
      needsDeepEquals: needsDeepEquals,
    );
  }

  /// The `Unknown<Wrapper>` variant of a lenient union: what `fromJson`
  /// returns for a discriminator value the union has no variant for.
  ///
  /// It holds the raw payload, so the client can log it or forward it, and
  /// `toJson` hands it back untouched. Equality is deep: the payload is
  /// arbitrary JSON, whose nested maps and lists `==` would compare by
  /// identity.
  Class _buildUnknownVariantClass({
    required String className,
    required String wrapperClassName,
    required String discriminatorPropertyName,
    required bool isPolymorphic,
  }) {
    return Class((c) {
      c.modifier = _classModifier;
      c.name = className;
      c.implements.add(refer(wrapperClassName));
      c.docs.addAll([
        '/// A [$wrapperClassName] with a `$discriminatorPropertyName` this client does not know,',
        '/// typically a variant added to the API after the client was generated.',
        '///',
        '/// [$wrapperClassName.fromJson] returns it instead of throwing, so one unknown',
        '/// variant does not fail the decoding of the payload around it. A',
        '/// missing or null `$discriminatorPropertyName` is still rejected.',
        '///',
        '/// [json] is the payload as received, kept by reference: do not mutate it.',
      ]);
      c.fields.add(
        Field((f) {
          f.modifier = FieldModifier.final$;
          f.name = 'json';
          f.type = refer('Map<String, dynamic>');
        }),
      );
      c.constructors.add(
        Constructor((ctor) {
          ctor.constant = true;
          ctor.requiredParameters.add(
            Parameter((p) {
              p.name = 'json';
              p.toThis = true;
            }),
          );
        }),
      );
      c.methods.add(
        Method((m) {
          m.annotations.add(refer('override'));
          m.name = 'toJson';
          m.returns = refer(isPolymorphic ? 'Object?' : 'Map<String, dynamic>');
          m.lambda = true;
          m.body = const Code('json');
        }),
      );
      c.methods.add(
        Method((m) {
          m.annotations.add(refer('override'));
          m.name = 'operator ==';
          m.returns = refer('bool');
          m.requiredParameters.add(
            Parameter((p) {
              p.name = 'other';
              p.type = refer('Object');
            }),
          );
          m.lambda = true;
          m.body = Code(
            'identical(this, other) || '
            'other is $className && _deepEquals(json, other.json)',
          );
        }),
      );
      c.methods.add(
        Method((m) {
          m.annotations.add(refer('override'));
          m.name = 'hashCode';
          m.type = MethodType.getter;
          m.returns = refer('int');
          m.lambda = true;
          m.body = const Code('_deepHash(json)');
        }),
      );
    });
  }

  /// Number of required and declared properties of a schema, used to order
  /// the variants a discriminator-less `fromJson` tries.
  ({int required, int total}) _schemaShape(SchemaObject schema) {
    if (schema is ObjectSchema) {
      return (
        required: schema.required.length,
        total: schema.properties.length,
      );
    }
    if (schema is AllOfSchema) {
      var req = 0;
      var total = 0;
      for (final member in schema.schemas) {
        final shape = _schemaShape(member);
        req += shape.required;
        total += shape.total;
      }
      return (required: req, total: total);
    }
    if (schema is OneOfSchema) {
      // A union accepts any of its branches, so the payload it is guaranteed
      // to require is the narrowest one: the minimum required count across
      // branches. The total is the widest branch, since that is the most a
      // payload of this union can carry. Without this a nested union scored
      // (0, 0) and was always tried last among the class-shaped branches.
      int? req;
      var total = 0;
      for (final variant in schema.variants) {
        if (isCyclicRef(variant)) continue;
        final shape = _schemaShape(variant);
        req =
            req == null
                ? shape.required
                : (shape.required < req ? shape.required : req);
        if (shape.total > total) total = shape.total;
      }
      return (required: req ?? 0, total: total);
    }
    return (required: 0, total: 0);
  }

  /// Resolves a whole schema as a single `value` field — used by the classes
  /// that hold a non-object `oneOf` branch.
  _ResolvedProp _resolveValueProp(String ownerSpecName, SchemaObject schema) {
    final dartType = _dartType(ownerSpecName, schema);
    final isListType = dartType.startsWith('List<');
    return _ResolvedProp(
      specName: 'value',
      fieldName: 'value',
      dartType: dartType,
      isNullable: false,
      isRequired: true,
      isListType: isListType,
      isMapType: dartType.startsWith('Map<'),
      isCyclic: false,
      isCyclicTarget: null,
      cyclicTargetSpecName: null,
      isEnumType: schema is EnumSchema,
      isPrimitive: schema is PrimitiveSchema,
      isDateTime: schema is PrimitiveSchema && schema.format == 'date-time',
      dateTimeIsTimestamp:
          schema is PrimitiveSchema &&
          schema.format == 'date-time' &&
          _dateTimeConverter == DateTimeConverter.timestamp,
      isListOfGenerated:
          isListType && schema is ArraySchema && _isGeneratedType(schema.items),
      isMapOfGenerated: false,
      schema: schema,
    );
  }

  Class _buildValueVariantClass({
    required String className,
    required String wrapperClassName,
    required _ResolvedProp valueProp,
    required bool isPolymorphic,
  }) {
    final decode = _fromJsonExpr(valueProp, 'json', nullable: false);
    final encode = _toJsonExpr(valueProp);
    return Class((c) {
      c.modifier = _classModifier;
      c.name = className;
      c.extend = refer(wrapperClassName);
      c.fields.add(
        Field((f) {
          f.modifier = FieldModifier.final$;
          f.name = 'value';
          f.type = refer(valueProp.dartType);
        }),
      );
      c.constructors.add(
        Constructor((ctor) {
          ctor.constant = true;
          ctor.requiredParameters.add(
            Parameter((p) {
              p.name = 'value';
              p.toThis = true;
            }),
          );
        }),
      );
      c.constructors.add(
        Constructor((ctor) {
          ctor.factory = true;
          ctor.name = 'fromJson';
          ctor.lambda = true;
          ctor.requiredParameters.add(
            Parameter((p) {
              p.name = 'json';
              p.type = refer('Object?');
            }),
          );
          ctor.body = Code('$className($decode)');
        }),
      );
      c.methods.add(
        Method((m) {
          m.annotations.add(refer('override'));
          m.name = 'toJson';
          m.returns = refer(isPolymorphic ? 'Object?' : 'Map<String, dynamic>');
          m.lambda = true;
          m.body = Code(encode);
        }),
      );
      c.methods.add(
        Method((m) {
          m.annotations.add(refer('override'));
          m.name = 'operator ==';
          m.returns = refer('bool');
          m.requiredParameters.add(
            Parameter((p) {
              p.name = 'other';
              p.type = refer('Object');
            }),
          );
          m.lambda = true;
          final cmp =
              valueProp.isListType
                  ? '_listEquals(value, other.value)'
                  : 'value == other.value';
          m.body = Code(
            'identical(this, other) || other is $className && $cmp',
          );
        }),
      );
      c.methods.add(
        Method((m) {
          m.annotations.add(refer('override'));
          m.name = 'hashCode';
          m.type = MethodType.getter;
          m.returns = refer('int');
          m.lambda = true;
          m.body = Code(
            valueProp.isListType ? 'Object.hashAll(value)' : 'value.hashCode',
          );
        }),
      );
    });
  }

  // ---------------------------------------------------------------------------
  // Property resolution helpers
  // ---------------------------------------------------------------------------

  /// [multipartBody]: see [_specsFor].
  List<_ResolvedProp> _resolveProperties(
    String specName,
    ObjectSchema schema, {
    bool multipartBody = false,
  }) {
    final result = <_ResolvedProp>[];

    for (final prop in schema.properties) {
      final fieldName = _registry.dartFieldName(specName, prop.specName);
      // A readOnly property is absent from what the caller builds, and a
      // writeOnly one from what the server answers: `required` only holds in
      // the other direction, so the one class has to accept both.
      final isAny = isUntypedSchema(prop.schema);
      // An untyped value may be null: `Object?`, with no wrapper nullability.
      final isNullable =
          isAny ||
          !prop.isRequired ||
          prop.schema.isNullable ||
          prop.isReadOnly ||
          prop.isWriteOnly;

      if (isCyclicRef(prop.schema) && !_isCyclicArrayRef(prop.schema)) {
        final targetName = cyclicRefTargetName(prop.schema);
        final targetClass = _registry.dartClassName(targetName);
        result.add(
          _ResolvedProp(
            specName: prop.specName,
            fieldName: fieldName,
            dartType: targetClass,
            isNullable: true, // cyclic refs are always nullable
            isRequired: prop.isRequired,
            isReadOnly: prop.isReadOnly,
            isWriteOnly: prop.isWriteOnly,
            isListType: false,
            isMapType: false,
            isCyclic: true,
            isCyclicTarget: targetClass,
            cyclicTargetSpecName: targetName,
            isEnumType: false,
            isPrimitive: false,
            isDateTime: false,
            dateTimeIsTimestamp: false,
            isListOfGenerated: false,
            isMapOfGenerated: false,
            schema: prop.schema,
            constraints: prop.constraints,
            description: prop.description,
          ),
        );
        continue;
      }

      // A file of a multipart body, alone or in an array. Its value is the
      // MultipartFile itself: toJson() hands it over untouched, and the
      // service encodes it as a file part.
      final isFile = multipartBody && isBinarySchema(prop.schema);
      final dartType =
          isFile
              ? (prop.schema is ArraySchema
                  ? 'List<${dioRef('MultipartFile')}>'
                  : dioRef('MultipartFile'))
              : isAny
              ? 'Object'
              : _dartType(specName, prop.schema);
      final isListType = dartType.startsWith('List<');
      final isMapType =
          dartType.startsWith('Map<') || dartType == 'Map<String, dynamic>';
      final isEnumType = prop.schema is EnumSchema;
      final isPrimitive = prop.schema is PrimitiveSchema;
      final isDateTime =
          prop.schema is PrimitiveSchema &&
          (prop.schema as PrimitiveSchema).format == 'date-time';
      final dateTimeIsTimestamp =
          isDateTime && _dateTimeConverter == DateTimeConverter.timestamp;
      final isListOfGenerated =
          isListType &&
          prop.schema is ArraySchema &&
          _isGeneratedType((prop.schema as ArraySchema).items);
      final isMapOfGenerated =
          isMapType &&
          prop.schema is ObjectSchema &&
          (prop.schema as ObjectSchema).name != null;

      result.add(
        _ResolvedProp(
          specName: prop.specName,
          fieldName: fieldName,
          dartType: dartType,
          isNullable: isNullable,
          isRequired: prop.isRequired,
          isReadOnly: prop.isReadOnly,
          isWriteOnly: prop.isWriteOnly,
          isListType: isListType,
          isMapType: isMapType,
          isCyclic: false,
          isCyclicTarget: null,
          cyclicTargetSpecName: null,
          isEnumType: isEnumType,
          isPrimitive: isPrimitive,
          isDateTime: isDateTime,
          dateTimeIsTimestamp: dateTimeIsTimestamp,
          isListOfGenerated: isListOfGenerated,
          isMapOfGenerated: isMapOfGenerated,
          isFile: isFile,
          isAny: isAny,
          schema: prop.schema,
          constraints: prop.constraints,
          description: prop.description,
        ),
      );
    }

    // Sort alphabetically by field name
    result.sort((a, b) => a.fieldName.compareTo(b.fieldName));
    return result;
  }

  /// Whether [schema] is a generated class, with `fromJson` and `toJson`.
  ///
  /// An `allOf` wrapping a single primitive component is not: it names a
  /// `typedef` of the primitive (see [_primitiveMember]).
  bool _isGeneratedType(SchemaObject schema) {
    if (_isCyclicArrayRef(schema)) return false;
    return isCyclicRef(schema) ||
        (schema is ObjectSchema && schema.name != null) ||
        (schema is EnumSchema && schema.name != null) ||
        (schema is AllOfSchema &&
            schema.name != null &&
            !isUntypedSchema(schema) &&
            aliasTarget(schema) is! ArraySchema &&
            _primitiveMember(schema) == null) ||
        (schema is OneOfSchema && schema.name != null);
  }

  /// [schema] itself when it is a primitive, the primitive component it only
  /// wraps when it is a one-member allOf around one (see [_primitiveMember]),
  /// or `null`.
  PrimitiveSchema? _primitiveOf(SchemaObject? schema) => switch (schema) {
    final PrimitiveSchema prim => prim,
    final AllOfSchema wrapper => _primitiveMember(wrapper),
    _ => null,
  };

  /// The primitive component an `allOf` is an alias of, when it wraps a
  /// single one: a `$ref` to a primitive component (a `typedef`), possibly
  /// made nullable (`{allOf: [{$ref: Score}], nullable: true}`), through any
  /// chain of such one-member wrappers (an alias of an alias). Null
  /// otherwise: a wrapper around an inline primitive is emitted as the class
  /// `_dartType` names for it — the wrapper's own name, not the leaf's — and
  /// so are wrappers around an object, an enum or a union. Those keep their
  /// class, `fromJson` and `toJson` included, and must not be converted as
  /// the primitive they wrap.
  PrimitiveSchema? _primitiveMember(AllOfSchema schema) {
    if (schema.schemas.length != 1) return null;
    return switch (schema.schemas.single) {
      // Only a named primitive component is a typedef; an inline one (the
      // leaf of `Inner: {allOf: [{type: string}]}`) leaves the wrapper a
      // class, however many wrappers stand above it.
      final PrimitiveSchema prim when prim.name != null => prim,
      final AllOfSchema nested => _primitiveMember(nested),
      _ => null,
    };
  }

  // ---------------------------------------------------------------------------
  // Type mapping
  // ---------------------------------------------------------------------------

  /// Whether [array] ends, at any depth, in anonymous maps with typed values.
  /// Its component typedef keeps them raw (see [_arraySpecs]), so a field
  /// spells out its own type instead of naming the typedef.
  bool _hasTypedMapArrayItems(ArraySchema array) => switch (aliasTarget(
    array.items,
  )) {
    ArraySchema nested => _hasTypedMapArrayItems(nested),
    ObjectSchema(
      name: null,
      properties: [],
      additionalProperties: SchemaObject(),
    ) =>
      true,
    _ => false,
  };

  /// Whether [schema] refers back, directly or through aliases, to an array
  /// component being expanded. The typedef cannot be recursive nor supply a
  /// codec, so the list stays as received from there on.
  bool _isCyclicArrayRef(SchemaObject schema) {
    final target = aliasTarget(schema);
    return isCyclicRef(target) &&
        _arrayComponents.contains(cyclicRefTargetName(target));
  }

  String _dartType(String schemaName, SchemaObject schema) {
    if (_isCyclicArrayRef(schema)) return 'List<dynamic>';
    if (isCyclicRef(schema)) {
      return _registry.dartClassName(cyclicRefTargetName(schema));
    }
    if (aliasTarget(schema) case final ArraySchema array
        when schema is AllOfSchema) {
      if (_hasTypedMapArrayItems(array)) return _dartType(schemaName, array);
    }
    return switch (schema) {
      PrimitiveSchema() => _primitiveType(schema.primitiveType, schema.format),
      ArraySchema() => 'List<${_elementType(schemaName, schema.items)}>',
      ObjectSchema() when schema.name != null => _registry.dartClassName(
        schema.name!,
      ),
      ObjectSchema(properties: []) => _additionalPropsType(
        schemaName,
        _inlineMapValue(schema),
      ),
      ObjectSchema() => 'Map<String, dynamic>',
      EnumSchema() when schema.name != null => _registry.dartClassName(
        schema.name!,
      ),
      // An enum no property owns (an additionalProperties value, a oneOf
      // variant's property...) has no class: its wire type is all there is.
      EnumSchema() => _enumWireType(schema),
      AllOfSchema() when isUntypedSchema(schema) => 'Object?',
      AllOfSchema() when schema.name != null => _registry.dartClassName(
        schema.name!,
      ),
      OneOfSchema() when schema.name != null => _registry.dartClassName(
        schema.name!,
      ),
      AnySchema() => 'Object?',
      NullSchema() => 'dynamic',
      _ => 'dynamic',
    };
  }

  /// Dart type of a list item or map value: [_dartType], with `?` when
  /// [schema] is nullable (`items: {anyOf: [{$ref: X}, {type: 'null'}]}`,
  /// `items: {type: string, nullable: true}`...).
  String _elementType(String schemaName, SchemaObject schema) {
    final type = _dartType(schemaName, schema);
    return schema.isNullable && type != 'dynamic' && !type.endsWith('?')
        ? '$type?'
        : type;
  }

  String _primitiveType(String primitiveType, String? format) {
    final strong = _scalars.dartType(primitiveType, format);
    if (strong != null) return strong;
    if (primitiveType == 'string' && format == 'date-time') return 'DateTime';
    return switch (primitiveType) {
      'string' => 'String',
      'integer' => 'int',
      'number' => 'double',
      numericPrimitiveType => 'num',
      'boolean' => 'bool',
      _ => 'dynamic',
    };
  }

  String _additionalPropsType(String schemaName, Object? additionalProperties) {
    if (additionalProperties == null || additionalProperties == true) {
      return 'Map<String, dynamic>';
    }
    if (additionalProperties == false) {
      return 'Map<String, dynamic>'; // shouldn't reach here, filtered above
    }
    if (additionalProperties is SchemaObject) {
      final valueType = _elementType(schemaName, additionalProperties);
      return 'Map<String, $valueType>';
    }
    return 'Map<String, dynamic>';
  }

  // ---------------------------------------------------------------------------
  // fromJson / toJson expressions
  // ---------------------------------------------------------------------------

  String _fromJsonExpr(
    _ResolvedProp p,
    String jsonAccess, {
    required bool nullable,
  }) {
    if (p.isCyclic) {
      return '${p.dartType}.fromJson($jsonAccess as Map<String, dynamic>)';
    }
    if (p.isFile) {
      return p.isListType
          ? '($jsonAccess as List<dynamic>).cast<${dioRef('MultipartFile')}>()'
          : '$jsonAccess as ${dioRef('MultipartFile')}';
    }

    final schema = p.schema;
    if (schema == null) return jsonAccess;
    if (_isCyclicArrayRef(schema)) return '$jsonAccess as List<dynamic>';

    if (schema is PrimitiveSchema) {
      return _primitiveFromJson(schema, jsonAccess);
    }

    if (schema is ArraySchema) {
      final itemType = _elementType('', schema.items);
      final itemExpr = _schemaFromJsonExpr(schema.items, 'e', itemType);
      if (itemExpr == 'e') {
        return '($jsonAccess as List<dynamic>).cast<$itemType>()';
      }
      return '($jsonAccess as List<dynamic>).map((e) => $itemExpr).toList()';
    }

    if (schema is ObjectSchema && schema.name != null) {
      final cls = _registry.dartClassName(schema.name!);
      return '$cls.fromJson($jsonAccess as Map<String, dynamic>)';
    }

    if (schema is ObjectSchema) {
      return _inlineMapFromJson(schema, jsonAccess);
    }

    if (schema is EnumSchema && schema.name != null) {
      final cls = _registry.dartClassName(schema.name!);
      return '$cls.fromJson(${_enumWireFromJson(schema, jsonAccess)})';
    }

    if (schema is AllOfSchema && schema.name != null) {
      return _allOfFromJsonVar(schema, jsonAccess);
    }

    if (schema is OneOfSchema && schema.name != null) {
      return _oneOfFromJsonVar(schema, jsonAccess);
    }

    if (schema is EnumSchema) {
      return _enumWireFromJson(schema, jsonAccess);
    }

    return '$jsonAccess as dynamic';
  }

  /// Dart type of the wire value of [schema]: the type of an inline enum that
  /// has no generated class.
  String _enumWireType(EnumSchema schema, {String? specName}) => switch (schema
      .enumType) {
    'number' when _inlineMapValueModels.contains(specName ?? schema.name) =>
      'num',
    'integer' => 'int',
    'number' => 'double',
    'boolean' => 'bool',
    _ => 'String',
  };

  String _enumWireFromJson(EnumSchema schema, String access) =>
      _enumWireType(schema) == 'double'
          ? '($access as num).toDouble()'
          : '$access as ${_enumWireType(schema)}';

  String _primitiveFromJson(PrimitiveSchema schema, String jsonAccess) {
    final strong = _scalars.fromJson(
      schema.primitiveType,
      schema.format,
      jsonAccess,
    );
    if (strong != null) return strong;
    if (schema.primitiveType == 'string' && schema.format == 'date-time') {
      if (_dateTimeConverter == DateTimeConverter.timestamp) {
        return 'DateTime.fromMillisecondsSinceEpoch($jsonAccess as int)';
      }
      return 'DateTime.parse($jsonAccess as String)';
    }
    return switch (schema.primitiveType) {
      'string' => '$jsonAccess as String',
      'integer' => '$jsonAccess as int',
      'number' => '($jsonAccess as num).toDouble()',
      numericPrimitiveType => '$jsonAccess as num',
      'boolean' => '$jsonAccess as bool',
      _ => '$jsonAccess as dynamic',
    };
  }

  /// Generates a fromJson expression for a schema used as a list item or map value.
  ///
  /// A nullable item decodes `null` as `null` rather than handing it to the
  /// item's decoder.
  String _schemaFromJsonExpr(
    SchemaObject schema,
    String varName,
    String type, {
    bool inlineMap = false,
  }) {
    final primitive = inlineMap ? _primitiveOf(schema) : null;
    final expr =
        primitive?.primitiveType == 'integer'
            ? _inlineMapIntegerFromJson(varName)
            : _nonNullSchemaFromJsonExpr(
              schema,
              varName,
              type,
              inlineMap: inlineMap,
            );
    if (!schema.isNullable || expr == varName) return expr;
    return '$varName == null ? null : $expr';
  }

  /// Decodes [access] with a file-level helper, for the same reason as
  /// [_inlineMapFromJson].
  String _inlineMapIntegerFromJson(String access) {
    _needsIntFromJson = true;
    return '_intFromJson($access)';
  }

  String _nonNullSchemaFromJsonExpr(
    SchemaObject schema,
    String varName,
    String type, {
    required bool inlineMap,
  }) {
    if (aliasTarget(schema) case final ArraySchema array when inlineMap) {
      return _nestedArrayFromJson(array, varName, inlineMap: true);
    }
    if (aliasTarget(schema) case EnumSchema(
      enumType: 'integer',
    ) when inlineMap) {
      final decode = _inlineMapIntegerFromJson(varName);
      final name = schema.name;
      return name == null
          ? decode
          : '${_registry.dartClassName(name)}.fromJson($decode)';
    }
    if (_isCyclicArrayRef(schema)) return '$varName as List<dynamic>';
    if (isCyclicRef(schema)) {
      final targetClass = _registry.dartClassName(cyclicRefTargetName(schema));
      return '$targetClass.fromJson($varName as Map<String, dynamic>)';
    }
    return switch (schema) {
      PrimitiveSchema() => _primitiveFromJsonVar(schema, varName),
      ObjectSchema() when schema.name != null =>
        '${_registry.dartClassName(schema.name!)}.fromJson($varName as Map<String, dynamic>)',
      ObjectSchema(properties: [])
          when schema.additionalProperties is SchemaObject =>
        _inlineMapFromJson(schema, varName),
      EnumSchema() when schema.name != null => _enumFromJsonVar(
        schema,
        varName,
      ),
      EnumSchema() => _enumWireFromJson(schema, varName),
      ArraySchema() => _nestedArrayFromJson(schema, varName),
      AllOfSchema() when schema.name != null => _allOfFromJsonVar(
        schema,
        varName,
      ),
      OneOfSchema() when schema.name != null => _oneOfFromJsonVar(
        schema,
        varName,
      ),
      _ => varName, // primitive or unrecognized — emit as-is
    };
  }

  /// The `additionalProperties` of [schema] as a typed map declares them: the
  /// value schema (see [_normalizeInlineMapValue]), a `bool` or null.
  Object? _inlineMapValue(ObjectSchema schema) {
    final value = schema.additionalProperties;
    return value is SchemaObject ? _normalizeInlineMapValue(value) : value;
  }

  SchemaObject _normalizeInlineMapValue(SchemaObject value) {
    final target = aliasTarget(value);
    if (isCyclicRef(value) &&
        !value.isNullable &&
        _nullableComponents.contains(cyclicRefTargetName(value))) {
      return cyclicRefWithNullability(value, true);
    }
    // Keep JSON numbers in their original int or double form when no
    // strong numeric type applies.
    final preserveNumber = switch (_primitiveOf(value) ?? value) {
      PrimitiveSchema(primitiveType: 'number', :final format) =>
        format != 'float' &&
            format != 'double' &&
            !_scalars.isStrong('number', format),
      EnumSchema(name: null, enumType: 'number') => true,
      _ => false,
    };
    if (preserveNumber) {
      return PrimitiveSchema(
        primitiveType: numericPrimitiveType,
        isNullable: value.isNullable,
      );
    }
    if (target is ArraySchema) {
      final items = _normalizeInlineMapValue(target.items);
      if (!identical(items, target.items)) {
        return ArraySchema(items: items, isNullable: value.isNullable);
      }
    }
    return value;
  }

  String _inlineMapFromJson(ObjectSchema schema, String access) {
    final value = _inlineMapValue(schema);
    if (schema.properties.isNotEmpty || value is! SchemaObject) {
      return 'Map<String, dynamic>.from($access as Map)';
    }
    final valueType = _elementType('', value);
    final decode = _schemaFromJsonExpr(value, 'v', valueType, inlineMap: true);
    // A file-level helper: nested `.map<String, V>(...)` calls written in place
    // make the formatter's search explode.
    _needsMapFromJson = true;
    return '_mapFromJson<$valueType>($access, (v) => $decode)';
  }

  String _allOfFromJsonVar(AllOfSchema schema, String varName) {
    // An untyped alias is a typedef of `Object?` with no fromJson.
    if (isUntypedSchema(schema)) return varName;
    final cls = _registry.dartClassName(schema.name!);
    // Single-ref wrapper: the member may be a primitive or an enum rather than
    // an object, so it must not be cast to a Map.
    if (schema.schemas.length == 1) {
      final member = aliasTarget(schema);
      if (member is ArraySchema) return _nestedArrayFromJson(member, varName);
      // A primitive component is emitted as a typedef with no fromJson, and so
      // is an alias of one, however many wrappers deep.
      if (_primitiveMember(schema) case final primitive?) {
        return _primitiveFromJsonVar(primitive, varName);
      }
      if (member is EnumSchema) {
        return '$cls.fromJson(${_enumWireFromJson(member, varName)})';
      }
      // A union with a non-object branch takes its value uncast (a nullable
      // `$ref` to such a union is wrapped like this, see SchemaParser).
      if (member is OneOfSchema && member.name != null) {
        return _oneOfFromJsonVar(member, varName);
      }
    }
    return '$cls.fromJson($varName as Map<String, dynamic>)';
  }

  String _oneOfFromJsonVar(OneOfSchema schema, String varName) {
    final cls = _registry.dartClassName(schema.name!);
    // A union with a non-object branch takes Object?: the item may be a list
    // or a primitive, so it must not be cast to a Map.
    if (_layout.oneOfPlan.isPolymorphic(schema.name!)) {
      return '$cls.fromJson($varName)';
    }
    return '$cls.fromJson($varName as Map<String, dynamic>)';
  }

  String _primitiveFromJsonVar(PrimitiveSchema schema, String varName) {
    final strong = _scalars.fromJson(
      schema.primitiveType,
      schema.format,
      varName,
    );
    if (strong != null) return strong;
    if (schema.primitiveType == 'string' && schema.format == 'date-time') {
      if (_dateTimeConverter == DateTimeConverter.timestamp) {
        return 'DateTime.fromMillisecondsSinceEpoch($varName as int)';
      }
      return 'DateTime.parse($varName as String)';
    }
    return switch (schema.primitiveType) {
      'string' => '$varName as String',
      'integer' => '$varName as int',
      'number' => '($varName as num).toDouble()',
      numericPrimitiveType => '$varName as num',
      'boolean' => '$varName as bool',
      _ => varName,
    };
  }

  String _enumFromJsonVar(EnumSchema schema, String varName) {
    final cls = _registry.dartClassName(schema.name!);
    return '$cls.fromJson(${_enumWireFromJson(schema, varName)})';
  }

  String _nestedArrayFromJson(
    ArraySchema schema,
    String varName, {
    bool inlineMap = false,
  }) {
    final itemType = _elementType('', schema.items);
    final itemExpr = _schemaFromJsonExpr(
      schema.items,
      'e',
      itemType,
      inlineMap: inlineMap,
    );
    if (itemExpr == 'e') {
      return '($varName as List<dynamic>).cast<$itemType>()';
    }
    return '($varName as List<dynamic>).map((e) => $itemExpr).toList()';
  }

  String _toJsonExpr(_ResolvedProp p) {
    if (p.isFile) return p.fieldName;
    if (p.isCyclic) {
      return p.isNullable
          ? '${p.fieldName}!.toJson()'
          : '${p.fieldName}.toJson()';
    }

    final schema = p.schema;
    if (schema == null) return p.fieldName;
    // An untyped alias is an `Object?` with no toJson, and a recursive array
    // holds the JSON as received.
    if (isUntypedSchema(schema) || _isCyclicArrayRef(schema)) {
      return p.fieldName;
    }

    if (schema is PrimitiveSchema) {
      return _primitiveToJson(schema, p.fieldName, p.isNullable);
    }

    if (schema is ArraySchema) {
      return _arrayToJsonExpr(schema, p.fieldName, p.isNullable);
    }

    if (schema is ObjectSchema && schema.name != null) {
      final access = p.isNullable ? '${p.fieldName}!' : p.fieldName;
      return '$access.toJson()';
    }

    if (schema is ObjectSchema) {
      final access = p.isNullable ? '${p.fieldName}!' : p.fieldName;
      return _wireItemToJson(schema, access, 1) ?? p.fieldName;
    }

    if (schema is EnumSchema && schema.name != null) {
      final access = p.isNullable ? '${p.fieldName}!' : p.fieldName;
      return '$access.toJson()';
    }

    if (schema is AllOfSchema && schema.name != null) {
      if (aliasTarget(schema) case final ArraySchema array) {
        return _arrayToJsonExpr(array, p.fieldName, p.isNullable);
      }
      // A wrapped primitive is a typedef, serialized as the primitive.
      final primitive = _primitiveMember(schema);
      if (primitive != null) {
        return _primitiveToJson(primitive, p.fieldName, p.isNullable);
      }
      final access = p.isNullable ? '${p.fieldName}!' : p.fieldName;
      return '$access.toJson()';
    }

    if (schema is OneOfSchema && schema.name != null) {
      final access = p.isNullable ? '${p.fieldName}!' : p.fieldName;
      return '$access.toJson()';
    }

    return p.fieldName;
  }

  String _primitiveToJson(
    PrimitiveSchema schema,
    String fieldName,
    bool isNullable,
  ) {
    final strong = _scalars.toJson(
      schema.primitiveType,
      schema.format,
      isNullable ? '$fieldName!' : fieldName,
    );
    if (strong != null) return strong;
    if (schema.primitiveType == 'string' && schema.format == 'date-time') {
      final access = isNullable ? '$fieldName!' : fieldName;
      if (_dateTimeConverter == DateTimeConverter.timestamp) {
        return '$access.millisecondsSinceEpoch';
      }
      return '$access.toIso8601String()';
    }
    // Primitives serialize natively
    return fieldName;
  }

  String _arrayToJsonExpr(
    ArraySchema schema,
    String fieldName,
    bool isNullable,
  ) {
    final access = isNullable ? '$fieldName!' : fieldName;
    final e = schema.items.isNullable ? 'e?' : 'e';
    if (_isGeneratedType(schema.items)) {
      return '$access.map((e) => $e.toJson()).toList()';
    }
    final inner = _wireItemToJson(schema.items, e, 1);
    if (inner != null) return '$access.map((e) => $inner).toList()';
    // Primitive arrays: JSON serializable natively
    return fieldName;
  }

  /// The expression writing the array item or map value [v] as JSON, or null
  /// when it is JSON serializable as it is. Nested arrays are converted down
  /// to their leaves; [depth] names the lambda parameter of each level.
  String? _wireItemToJson(
    SchemaObject item,
    String v,
    int depth, {
    bool inlineMap = false,
  }) {
    if (aliasTarget(item) case final ArraySchema array) {
      final name = 'e$depth';
      final child = array.items;
      final access = child.isNullable ? '$name?' : name;
      final inner =
          _isGeneratedType(child)
              ? '$access.toJson()'
              : _wireItemToJson(child, access, depth + 1, inlineMap: inlineMap);
      return inner == null ? null : '$v.map(($name) => $inner).toList()';
    }
    if (item case ObjectSchema(
      name: null,
      properties: [],
      additionalProperties: SchemaObject(),
    )) {
      final value = _inlineMapValue(item) as SchemaObject;
      final name = 'v$depth';
      final access = value.isNullable ? '$name?' : name;
      final inner =
          _isGeneratedType(value)
              ? '$access.toJson()'
              : _wireItemToJson(value, access, depth + 1, inlineMap: true);
      return inner == null ? null : '$v.map((k, $name) => MapEntry(k, $inner))';
    }
    final primitive = _primitiveOf(item);
    if (inlineMap &&
        primitive?.primitiveType == 'number' &&
        primitive?.format == 'decimal' &&
        _scalars.isStrong('number', 'decimal')) {
      final access = item.isNullable ? v.substring(0, v.length - 1) : v;
      _needsDecimalToJson = true;
      return '_decimalToJson($access)';
    }
    if (primitive != null && !_isGeneratedType(item)) {
      final encoded = _primitiveToJson(primitive, v, false);
      return encoded == v ? null : encoded;
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Const-eligibility check
  // ---------------------------------------------------------------------------

  bool _isConstEligible(List<_ResolvedProp> props, {bool allowExtras = false}) {
    for (final p in props) {
      // DateTime is not const-eligible
      if (p.isDateTime) return false;
      // Neither are UuidValue and Decimal
      if (p.schema case PrimitiveSchema(
        :final primitiveType,
        :final format,
      ) when _scalars.isStrong(primitiveType, format)) {
        return false;
      }
      // The synthetic map has a constant default and can also accept a
      // constant map argument.
      if (allowExtras && p.specName == r'$additionalProperties') continue;
      // List and Map are not const-eligible
      if (p.isListType || p.isMapType) return false;
      // CyclicRef is not const-eligible
      if (p.isCyclic) return false;
      // Nested ObjectSchema is not const-eligible
      if (p.schema is ObjectSchema) return false;
      // ArraySchema is not const-eligible
      if (p.schema is ArraySchema) return false;
    }
    return true;
  }

  // ---------------------------------------------------------------------------
  // Enum identifier sanitization
  // ---------------------------------------------------------------------------

  String _sanitizeEnumIdentifier(String wire) {
    // Step 1: treat as string
    var s = wire;

    // Step 2: split on non-alphanumeric boundaries, then on camelCase boundaries
    final rawWords = s.split(RegExp(r'[^a-zA-Z0-9]+'));
    final words =
        rawWords
            .where((w) => w.isNotEmpty)
            .expand((w) => w.split(RegExp(r'(?<=[a-z])(?=[A-Z])')))
            .toList();
    final nonEmpty = words.where((w) => w.isNotEmpty).toList();

    if (nonEmpty.isEmpty) {
      s = 'enumEmpty';
    } else {
      // camelCase the segments: first lowercase, rest capitalized
      final first = nonEmpty.first.toLowerCase();
      final rest =
          nonEmpty
              .skip(1)
              .map((w) => w[0].toUpperCase() + w.substring(1).toLowerCase())
              .join();
      s = '$first$rest';

      // Handle SCREAMING_SNAKE: if original was all caps word, result is lowercase
      // e.g. IN_PROGRESS → inProgress (correct), ACTIVE → active (correct)
    }

    // Step 3: digit-leading prefix
    if (s.isNotEmpty && RegExp(r'^[0-9]').hasMatch(s)) {
      s = 'enum$s';
    }

    // Step 4: escape Dart keywords and the members an enum already has
    s = escapeEnumValue(s);

    return s;
  }

  // ---------------------------------------------------------------------------
  // Enum wire-value literal helper
  // ---------------------------------------------------------------------------

  Expression _wireToLiteral(String wire, String jsonType) {
    if (jsonType == 'String') return _stringLiteral(wire);
    if (jsonType == 'bool') return literalBool(wire == 'true');
    if (jsonType == 'int') {
      final n = int.tryParse(wire);
      if (n != null) return literalNum(n);
      onWarning?.call(
        'Enum wire value "$wire" could not be parsed as int; '
        'falling back to string literal.',
      );
      return _stringLiteral(wire);
    }
    final n = jsonType == 'num' ? num.tryParse(wire) : double.tryParse(wire);
    if (n != null) return literalNum(n);
    onWarning?.call(
      'Enum wire value "$wire" could not be parsed as a number; '
      'falling back to string literal.',
    );
    return _stringLiteral(wire);
  }

  /// A Dart string literal for [value], with `$`, quotes, backslashes and line
  /// breaks escaped.
  Expression _stringLiteral(String value) =>
      CodeExpression(Code(dartStringLiteral(value)));

  // ---------------------------------------------------------------------------
  // Sealed class fromJson factory builder
  // ---------------------------------------------------------------------------

  /// Dart class name for a `discriminator.mapping` target that is not itself a
  /// branch of this `oneOf`.
  ///
  /// A mapping pointing at a schema the document never declares is a spec
  /// error, and has to read as one: without this the lookup would surface the
  /// registry's internal [StateError] and abort the build with a message about
  /// the generator's own state instead of the user's spec.
  String _mappingTargetClassName(
    String specName,
    String wireValue,
    String targetSpecName,
  ) {
    try {
      return _registry.dartClassName(targetSpecName);
    } on StateError {
      throw OpenApiParseException(
        'Discriminator mapping of "$specName" maps "$wireValue" to '
        '"$targetSpecName", which is not a schema declared in this document. '
        'Point the mapping at a declared schema or remove the entry.',
        jsonPointer:
            '#/components/schemas/$specName/discriminator/mapping/$wireValue',
      );
    }
  }

  /// The message of the error an unrecognised discriminator value throws, as
  /// one string literal: the static text is escaped, the value `t` is
  /// interpolated at runtime.
  String _unknownDiscriminatorMessage(String className, String propertyName) {
    final head = dartStringLiteral('Unknown $className discriminator value: ');
    final tail = dartStringLiteral(' (key: $propertyName)');
    return '${head.substring(0, head.length - 1)}\$t${tail.substring(1)}';
  }

  Constructor _buildSealedFromJson(
    String specName,
    String className,
    String? discriminatorPropertyName,
    Map<String, String> wireToVariantSpec,
    List<_OneOfArm> arms, {
    required bool isPolymorphic,
    String? unknownClassName,
    String? defaultSpecName,
  }) {
    final classNameBySpec = {for (final a in arms) a.specName: a.className};
    final jsonType = isPolymorphic ? 'Object?' : 'Map<String, dynamic>';

    return Constructor((ctor) {
      ctor.factory = true;
      ctor.name = 'fromJson';
      ctor.requiredParameters.add(
        Parameter((p) {
          p.name = 'json';
          p.type = refer(jsonType);
        }),
      );

      if (discriminatorPropertyName != null) {
        final caseLines = <String>[];
        for (final entry in wireToVariantSpec.entries) {
          final variantClass =
              classNameBySpec[entry.value] ??
              _mappingTargetClassName(specName, entry.key, entry.value);
          caseLines.add(
            '  ${dartStringLiteral(entry.key)} => $variantClass.fromJson(json),',
          );
        }
        final defaultClass =
            defaultSpecName == null
                ? null
                : classNameBySpec[defaultSpecName] ??
                    _mappingTargetClassName(
                      specName,
                      'defaultMapping',
                      defaultSpecName,
                    );
        caseLines.add(
          defaultClass != null
              ? '  _ => $defaultClass.fromJson(json),'
              : unknownClassName != null
              ? '  _ => $unknownClassName(json),'
              : '  final t => throw ArgumentError(${_unknownDiscriminatorMessage(className, discriminatorPropertyName)}),',
        );
        final buffer = StringBuffer();
        if (isPolymorphic) {
          buffer.writeln(
            "if (json is! Map<String, dynamic>) {\n"
            "  throw ArgumentError('Expected a JSON object for $className, got \${json.runtimeType}');\n"
            "}",
          );
        }
        // Guard on the value, not on the key: a payload carrying the key with
        // a null value would otherwise reach `json[key]!` and fail with a bare
        // TypeError instead of a diagnosable ArgumentError.
        // With a `defaultMapping` a missing value is one more unmapped value.
        if (defaultClass != null) {
          buffer.writeln(
            "final discriminator = json[${dartStringLiteral(discriminatorPropertyName)}];",
          );
        } else {
          buffer.writeln(
            "final discriminator = json[${dartStringLiteral(discriminatorPropertyName)}];\n"
            "if (discriminator == null) {\n"
            '  throw ArgumentError(${dartStringLiteral('Missing or null discriminator "$discriminatorPropertyName" in JSON')});\n'
            "}",
          );
        }
        final switchBody =
            "switch (discriminator${defaultClass != null ? '?' : ''}.toString()) {\n${caseLines.join('\n')}\n}";
        // Branches listed by several unions implement all of them. When every
        // arm implements the same two or more unions, none of them is the
        // common supertype of the arms: Dart infers `Object` for the switch
        // and rejects the return. The generated library pins language version
        // 3.0, which does not push the declared type into the arms, so the
        // switch is cast to this union instead. Left out otherwise, to keep
        // the output of a union that already compiles unchanged.
        final unionsByVariant = [
          for (final variant in wireToVariantSpec.values)
            _layout.unionsImplementedBy(variant).toSet(),
        ];
        final sharesBranches =
            unionsByVariant.isNotEmpty &&
            unionsByVariant
                    .reduce((common, unions) => common.intersection(unions))
                    .length >
                1;
        buffer.write(
          sharesBranches
              ? 'return $switchBody as $className;'
              : 'return $switchBody;',
        );
        ctor.body = Code(buffer.toString());
        return;
      }

      // No discriminator: try the variants and keep the first that decodes.
      // Order is by descending specificity — most required properties first,
      // then most declared properties, then spec order. A payload that
      // satisfies both a narrow and a wide variant belongs to the wide one:
      // trying the narrow one first would swallow every superset of it.
      // See [_sortArmsByShape].
      final ordered = [...arms];
      _sortArmsByShape(ordered);
      // The consumer of the generated client never reads this file, so the
      // heuristic and its failure mode have to travel with the code.
      ctor.docs.addAll([
        '/// Decodes [json] into one of the variants of [$className].',
        '///',
        '/// This union declares no `discriminator`, so the variant is inferred',
        '/// from the payload: each candidate is tried in turn and the first one',
        '/// that decodes wins. The order is fixed at generation time, from the',
        '/// most specific shape to the least:',
        '///',
        for (var i = 0; i < ordered.length; i++)
          '/// ${i + 1}. [${ordered[i].className}]',
        '///',
        '/// Every error raised while trying a variant is swallowed, including a',
        '/// genuine failure deep inside a nested `fromJson`. A payload that no',
        '/// variant accepts surfaces as a [FormatException] here, with no trace',
        '/// of why each candidate was rejected — and a payload that two variants',
        '/// both accept is resolved by the order above, not by the server\'s',
        '/// intent.',
        '///',
        '/// Add `discriminator.propertyName` to this schema in the OpenAPI',
        '/// document to replace the whole heuristic with an exact lookup.',
      ]);
      final buffer = StringBuffer();
      for (final arm in ordered) {
        if (arm.isMapShaped && isPolymorphic) {
          buffer.writeln(
            'if (json is Map<String, dynamic>) {\n'
            '  try {\n'
            '    return ${arm.className}.fromJson(json);\n'
            '  } catch (_) {}\n'
            '}',
          );
        } else {
          buffer.writeln(
            'try {\n'
            '  return ${arm.className}.fromJson(json);\n'
            '} catch (_) {}',
          );
        }
      }
      buffer.write(
        "throw FormatException('$className.fromJson: no variant matched the payload');",
      );
      ctor.body = Code(buffer.toString());
    });
  }
}

/// Sorts [arms] into the order a discriminator-less `fromJson` should try them:
/// most specific first.
///
/// "Specificity" is the shape of the variant's JSON object: first its number of
/// **required** properties, then its number of declared properties. Value-held
/// branches (arrays, primitives, enums) count as zero on both and therefore
/// sort last, which is what we want — they accept the payloads no object
/// variant claimed.
///
/// The order must be **descending** because the generated dispatch keeps the
/// first variant that decodes without throwing, and a narrow variant accepts
/// every payload of a wider one: `Customer{id}` ⊂ `Driver{id, license}`, so
/// trying `Customer` first would swallow every `Driver`. Descending order makes
/// the wider variant win, which is the only choice that can ever be right when
/// one variant's required set is a subset of another's.
///
/// The tie-break is the arm's original index, i.e. the order the variants are
/// declared in the spec. It has to be explicit: [List.sort] is not stable, so
/// without it two same-shaped variants could swap between runs and change the
/// generated file for an unchanged spec.
///
/// Cases that stay ambiguous by design: two variants with the same required
/// set and the same property count are decided by declaration order alone, and
/// a payload carrying extra unknown keys still matches whichever variant
/// tolerates it first. Both are unresolvable from the shape of the schema — the
/// spec-level fix is `discriminator.propertyName`, and the generated dartdoc
/// says so.
void _sortArmsByShape(List<_OneOfArm> arms) {
  final indexed = [
    for (var i = 0; i < arms.length; i++) (index: i, arm: arms[i]),
  ];
  indexed.sort((a, b) {
    final byRequired = b.arm.requiredCount.compareTo(a.arm.requiredCount);
    if (byRequired != 0) return byRequired;
    final byTotal = b.arm.propertyCount.compareTo(a.arm.propertyCount);
    if (byTotal != 0) return byTotal;
    return a.index.compareTo(b.index);
  });
  for (var i = 0; i < arms.length; i++) {
    arms[i] = indexed[i].arm;
  }
}

/// One branch of a `oneOf`, as seen by the generated `fromJson` dispatch.
///
/// [isMapShaped] is false for branches held by a generated value class
/// (arrays, primitives, enums) — those decode from a non-object payload.
typedef _OneOfArm =
    ({
      String specName,
      String className,
      bool isMapShaped,
      int requiredCount,
      int propertyCount,
    });

/// Everything one schema contributes to the file it is emitted in.
///
/// A file may hold several schemas (a `oneOf` cluster), so the top-level
/// helpers are requested here and emitted once per file by [ModelGenerator].
final class _SchemaSpecs {
  final List<Spec> body;
  final Set<String> imports;
  final bool needsUndefined;
  final bool needsListEquals;
  final bool needsMapEquals;
  final bool needsDeepEquals;

  const _SchemaSpecs({
    this.body = const [],
    this.imports = const {},
    this.needsUndefined = false,
    this.needsListEquals = false,
    this.needsMapEquals = false,
    this.needsDeepEquals = false,
  });
}

// ---------------------------------------------------------------------------
// Top-level helper spec builders
// ---------------------------------------------------------------------------

/// Decodes a JSON object as a map, value by value.
Method _mapFromJsonMethod() => Method((m) {
  m.name = '_mapFromJson';
  m.types.add(refer('V'));
  m.returns = refer('Map<String, V>');
  m.requiredParameters.addAll([
    Parameter((p) {
      p.name = 'json';
      p.type = refer('Object?');
    }),
    Parameter((p) {
      p.name = 'decode';
      p.type = refer('V Function(dynamic)');
    }),
  ]);
  m.lambda = true;
  m.body = const Code(
    '(json as Map).map((k, v) => MapEntry(k as String, decode(v)))',
  );
});

/// Encodes a `Decimal` as a JSON number, exactly when it is an integer.
Method _decimalToJsonMethod() => Method((m) {
  m.name = '_decimalToJson';
  m.returns = refer('num?');
  m.requiredParameters.add(
    Parameter((p) {
      p.name = 'value';
      p.type = refer('Object?');
    }),
  );
  m.lambda = true;
  m.body = const Code("value == null ? null : num.parse('\$value')");
});

/// Sentinel class for nullable-field detection in copyWith.
final _undefinedSentinelClass = Class((c) {
  c.name = '_Undefined';
  c.constructors.add(Constructor((ctor) => ctor.constant = true));
});

final _undefinedSentinelField = Field((f) {
  f.modifier = FieldModifier.constant;
  f.name = '_undefined';
  f.type = refer('_Undefined');
  f.assignment = refer('_Undefined').call([]).code;
});

/// `_listEquals<T>` helper — compares two nullable lists element-by-element.
Method _listEqualsMethod() => Method((m) {
  m.name = '_listEquals';
  m.returns = refer('bool');
  m.types.add(refer('T'));
  m.requiredParameters.addAll([
    Parameter((p) {
      p.name = 'a';
      p.type = refer('List<T>?');
    }),
    Parameter((p) {
      p.name = 'b';
      p.type = refer('List<T>?');
    }),
  ]);
  m.body = Block.of([
    ifStatement(
      refer('identical').call([refer('a'), refer('b')]),
      then: Block.of([literalTrue.returned.statement]),
    ),
    ifStatement(
      refer('a').equalTo(literalNull).or(refer('b').equalTo(literalNull)),
      then: Block.of([literalFalse.returned.statement]),
    ),
    ifStatement(
      refer('a').property('length').notEqualTo(refer('b').property('length')),
      then: Block.of([literalFalse.returned.statement]),
    ),
    forIndexStatement(
      'i',
      refer('a').property('length'),
      body: Block.of([
        ifStatement(
          refer('a').index(refer('i')).notEqualTo(refer('b').index(refer('i'))),
          then: Block.of([literalFalse.returned.statement]),
        ),
      ]),
    ),
    literalTrue.returned.statement,
  ]);
});

/// `_deepEquals` helper: structural equality of decoded JSON, which nests
/// maps and lists that `==` would compare by identity.
Method _deepEqualsMethod() => Method((m) {
  m.name = '_deepEquals';
  m.returns = refer('bool');
  m.requiredParameters.addAll([
    Parameter((p) {
      p.name = 'a';
      p.type = refer('Object?');
    }),
    Parameter((p) {
      p.name = 'b';
      p.type = refer('Object?');
    }),
  ]);
  m.body = const Code('''
if (identical(a, b)) return true;
if (a is Map && b is Map) {
  if (a.length != b.length) return false;
  for (final key in a.keys) {
    if (!b.containsKey(key) || !_deepEquals(a[key], b[key])) return false;
  }
  return true;
}
if (a is List && b is List) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!_deepEquals(a[i], b[i])) return false;
  }
  return true;
}
return a == b;''');
});

/// `_deepHash` helper: hash code consistent with `_deepEquals`. A map's hash
/// does not depend on its iteration order, as its equality does not.
Method _deepHashMethod() => Method((m) {
  m.name = '_deepHash';
  m.returns = refer('int');
  m.requiredParameters.add(
    Parameter((p) {
      p.name = 'value';
      p.type = refer('Object?');
    }),
  );
  m.body = const Code('''
if (value is Map) {
  var hash = 0;
  for (final entry in value.entries) {
    hash += Object.hash(_deepHash(entry.key), _deepHash(entry.value));
  }
  return hash;
}
if (value is List) return Object.hashAll(value.map(_deepHash));
return value.hashCode;''');
});

/// `_mapEquals<K, V>` helper — compares two nullable maps key-by-key.
Method _mapEqualsMethod() => Method((m) {
  m.name = '_mapEquals';
  m.returns = refer('bool');
  m.types.addAll([refer('K'), refer('V')]);
  m.requiredParameters.addAll([
    Parameter((p) {
      p.name = 'a';
      p.type = refer('Map<K, V>?');
    }),
    Parameter((p) {
      p.name = 'b';
      p.type = refer('Map<K, V>?');
    }),
  ]);
  m.body = Block.of([
    ifStatement(
      refer('identical').call([refer('a'), refer('b')]),
      then: Block.of([literalTrue.returned.statement]),
    ),
    ifStatement(
      refer('a').equalTo(literalNull).or(refer('b').equalTo(literalNull)),
      then: Block.of([literalFalse.returned.statement]),
    ),
    ifStatement(
      refer('a').property('length').notEqualTo(refer('b').property('length')),
      then: Block.of([literalFalse.returned.statement]),
    ),
    forEachStatement(
      'key',
      refer('a').property('keys'),
      body: Block.of([
        ifStatement(
          refer('b')
              .property('containsKey')
              .call([refer('key')])
              .negate()
              .or(
                refer('a')
                    .index(refer('key'))
                    .notEqualTo(refer('b').index(refer('key'))),
              ),
          then: Block.of([literalFalse.returned.statement]),
        ),
      ]),
    ),
    literalTrue.returned.statement,
  ]);
});

// ---------------------------------------------------------------------------
// Internal resolved-property record
// ---------------------------------------------------------------------------

final class _ResolvedProp {
  final String specName;
  final String fieldName;
  final String dartType;
  final bool isNullable;
  final bool isRequired;

  /// Declared `readOnly`: decoded, never encoded.
  final bool isReadOnly;

  /// Declared `writeOnly`: encoded, absent from what the server answers.
  final bool isWriteOnly;
  final bool isListType;
  final bool isMapType;
  final bool isCyclic;
  final String? isCyclicTarget;

  /// Spec name (not Dart class name) of a cyclic target, for [ModelLayout].
  final String? cyclicTargetSpecName;
  final bool isEnumType;
  final bool isPrimitive;
  final bool isDateTime;
  final bool dateTimeIsTimestamp;
  final bool isListOfGenerated;
  final bool isMapOfGenerated;

  /// A `required` `writeOnly` property: the field is nullable, since a
  /// response omits it, but the caller must still supply it.
  bool get isRequiredToBuild =>
      isRequired &&
      isWriteOnly &&
      !isReadOnly &&
      !(schema?.isNullable ?? false);

  /// A `required` `readOnly` property: the field is nullable, since the caller
  /// does not build it, but a response must carry it, so `fromJson` still
  /// rejects a payload without it (a `oneOf` dispatch relies on that).
  bool get isRequiredOnDecode =>
      isRequired &&
      isReadOnly &&
      !isWriteOnly &&
      !(schema?.isNullable ?? false);

  /// A `MultipartFile` (or a list of them) of a multipart body.
  final bool isFile;

  /// An untyped value: the field is `Object?` and is passed through as is.
  final bool isAny;
  final SchemaObject? schema;

  /// Validation keywords documented on the field. See
  /// [SchemaProperty.constraints].
  final Map<String, Object> constraints;

  /// The description of the property itself, emitted as the doc of its field.
  final String? description;

  const _ResolvedProp({
    required this.specName,
    required this.fieldName,
    required this.dartType,
    required this.isNullable,
    required this.isRequired,
    this.isReadOnly = false,
    this.isWriteOnly = false,
    required this.isListType,
    required this.isMapType,
    required this.isCyclic,
    required this.isCyclicTarget,
    required this.cyclicTargetSpecName,
    required this.isEnumType,
    required this.isPrimitive,
    required this.isDateTime,
    required this.dateTimeIsTimestamp,
    required this.isListOfGenerated,
    required this.isMapOfGenerated,
    this.isFile = false,
    this.isAny = false,
    required this.schema,
    this.constraints = const {},
    this.description,
  });
}

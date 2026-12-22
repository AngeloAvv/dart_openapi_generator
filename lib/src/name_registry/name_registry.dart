import '../layout/one_of_plan.dart';
import '../model/all_of_flattening.dart';
import '../model/openapi_parse_exception.dart';
import '../model/schema_object.dart';
import '../model/spec_document.dart';
import '../parser/operation_naming.dart';
import 'keyword_escaper.dart';
import 'name_converter.dart';
import 'unique_names.dart';

/// Core functions the generated model code calls unprefixed (`copyWith` and
/// `==`), and the core types it names in casts (`as int?`): a field must not
/// take their names and shadow them.
const Set<String> kReservedMemberNames = {
  'identical',
  'int',
  'bool',
  'double',
  'num',
};

/// Immutable registry mapping OpenAPI spec names to valid Dart identifiers.
///
/// Built once by [buildNameRegistry] from a [SpecDocument]. Never mutated
/// after construction. All generators query this registry; never re-derive
/// names independently.
///
/// Internal state:
///   - [_classNames]: spec component name → Dart class name
///     Example: `{'User' → 'User', 'payment_method' → 'PaymentMethod'}`
///   - [_fieldNames]: spec schema name → spec property name → Dart field name
///     Example: `{'User' → {'created_at' → 'createdAt', 'class' → 'class_'}}`
///
/// Exposed only via [dartClassName] and [dartFieldName].
final class NameRegistry {
  final Map<String, String> _classNames;
  final Map<String, Map<String, String>> _fieldNames;

  NameRegistry._internal(this._classNames, this._fieldNames);

  /// Every Dart class name the registry allocated.
  Iterable<String> get dartClassNames => _classNames.values;

  /// Returns the Dart class name for the spec component named [specName].
  ///
  /// Throws [StateError] if [specName] was not registered — this indicates a
  /// programming error (callers should only request names that exist in the spec).
  String dartClassName(String specName) =>
      _classNames[specName] ??
      (throw StateError(
        'NameRegistry has no entry for spec name "$specName". '
        'Registered names: ${_classNames.keys.join(", ")}',
      ));

  /// [dartClassName], or `null` when [specName] has no class.
  String? tryDartClassName(String specName) => _classNames[specName];

  /// Returns the Dart field name for [propertyName] on schema [schemaName].
  ///
  /// Throws [StateError] if the combination was not registered.
  String dartFieldName(String schemaName, String propertyName) =>
      _fieldNames[schemaName]?[propertyName] ??
      (throw StateError(
        'NameRegistry has no field entry for "$schemaName/$propertyName". '
        'Ensure "$schemaName" was registered and "$propertyName" is a property.',
      ));
}

/// Builds an immutable [NameRegistry] from [document].
///
/// Two-pass build:
///   Pass 1 — Collect all schema names:
///     - Component schemas: use the component map key as the spec name.
///     - Inline request body schemas from operations: name = `<OperationId>Request`
///       or `<Method><PathSegments>Request` fallback.
///     - Inline response schemas from operations: name = `<OperationId>Response`
///       or `<Method><PathSegments>Response` fallback.
///     - Property names within each ObjectSchema.
///   Pass 2 — Convert + validate:
///     - Apply [toClassIdentifier] to class names, [toMemberIdentifier] to
///       field names.
///     - Make every name unique (class names registry-wide, field names per
///       class).
///
/// Two spec names that convert to the same Dart name do not fail: the later
/// one gets a numeric suffix (`user_name` and `userName` → `userName`,
/// `userName2`). Names that would clash with generated members, Dart keywords,
/// the Dart core types or [reservedClassNames] are escaped or
/// suffixed the same way.
///
/// [reservedClassNames] are Dart class names generated outside the models
/// (the client and the services), which a schema must not take: all of them
/// are exported from the same barrel.
///
/// [oneOfPlan] is the document's `oneOf` classification. Pass the instance
/// shared with [ModelLayout] so the whole pipeline agrees on the synthesised
/// branch names; when omitted it is built here from [document].
NameRegistry buildNameRegistry(
  SpecDocument document, {
  OneOfPlan? oneOfPlan,
  Set<String> reservedClassNames = const {},
}) {
  final plan = oneOfPlan ?? OneOfPlan.build(document);
  // --- Pass 1: Collect ---
  // Map from spec name → first-seen spec location (for duplicate error messages)
  final classSpecNames = <String, String>{}; // specName → source description

  // Collect component schema names
  for (final entry in document.schemas.entries) {
    classSpecNames[entry.key] = '#/components/schemas/${entry.key}';
  }

  // Collect inline schema names from operations.
  //
  // Only "nameable" schema kinds (Object/Enum/OneOf/AllOf) that are truly
  // inline (schema.name == null, i.e. not a $ref to an existing component)
  // get a synthetic class name here. Array/Primitive bodies don't need a
  // wrapper class — the service generator resolves those directly (e.g.
  // `List<Foo>`) — and $ref bodies already have a registered name from the
  // component-schema pass above.
  //
  // [OpenApiParser] inserts the exact same set of schemas into
  // [SpecDocument.schemas] under these same computed names, so
  // [ModelGenerator] actually emits a file for every name registered here.
  bool isNameable(SchemaObject schema) =>
      schema.name == null &&
      (schema is ObjectSchema ||
          schema is EnumSchema ||
          schema is OneOfSchema ||
          schema is AllOfSchema);

  for (final op in document.operations) {
    final base = op.baseName;
    if (base.isEmpty) {
      throw OpenApiParseException(
        'Could not derive a non-empty base name for operation '
        '${op.method.toUpperCase()} ${op.path}. '
        'Provide a non-empty operationId or a non-empty path.',
        jsonPointer: '${op.path}:${op.method}',
      );
    }
    for (final variant in op.requestVariants) {
      final requestSchema = variant.requestBody?.schema;
      if (requestSchema != null && isNameable(requestSchema)) {
        final name = '$base${variant.requestBody!.suffix}Request';
        classSpecNames.putIfAbsent(
          name,
          () => '${op.path}:${op.method}:requestBody',
        );
      }
    }
    // Collect response schemas (200/201 typically have bodies)
    for (final response in op.responses.values) {
      final responseSchema = response.schema;
      if (responseSchema != null && isNameable(responseSchema)) {
        final suffix = responseSuffix(response.statusCode);
        final name = '$base$suffix';
        classSpecNames.putIfAbsent(
          name,
          () => '${op.path}:${op.method}:responses:${response.statusCode}',
        );
      }
    }
  }

  // Collect class names for oneOf branches that are not reusable components:
  // anonymous inline objects, and value-holding wrappers for array/primitive/
  // enum branches.
  //
  // These names are synthesised by [OneOfPlan], which already disambiguated
  // them against every schema key in the document (`FooString` → `FooString2`
  // when the user owns a `FooString` component). A plain assignment is
  // therefore safe: no key here can shadow one collected above, and using
  // `putIfAbsent` would only hide a collision from the pass-2 detector.
  for (final entry in plan.synthesizedSpecNames.entries) {
    classSpecNames[entry.key] = entry.value;
  }

  // Collect property names per schema
  // Key: owner spec name → property spec names, in spec order
  final fieldSpecNames = <String, Set<String>>{};

  void collectProperties(String schemaName, SchemaObject schema) {
    if (schema is ObjectSchema) {
      for (final prop in schema.properties) {
        fieldSpecNames.putIfAbsent(schemaName, () => {}).add(prop.specName);
      }
    } else if (schema is AllOfSchema) {
      // allOf: register all member ObjectSchema properties under the allOf schema name.
      // _emitAllOfClass creates a synthetic ObjectSchema with specName = schemaName,
      // so field lookups will be '$schemaName/$propName'.
      for (final prop in flattenAllOf(schema).properties.values) {
        fieldSpecNames.putIfAbsent(schemaName, () => {}).add(prop.specName);
      }
    } else if (schema is OneOfSchema) {
      // Register field names for embedded variant ObjectSchemas so that
      // _resolveProperties can call dartFieldName for variants that are NOT
      // registered as top-level document.schemas entries.
      for (var i = 0; i < schema.variants.length; i++) {
        final variant = schema.variants[i];
        if (variant is ObjectSchema) {
          // Use the variant's named identity if available; otherwise synthesise
          // a name so that anonymous inline variants are not silently skipped.
          // The plan may have renamed the branch to dodge a colliding name:
          // register the fields under the name the generator will ask for.
          final branch =
              plan
                  .branchesOf(schemaName)
                  .whereType<InlineObjectBranch>()
                  .where((b) => b.index == i)
                  .firstOrNull;
          final variantName =
              (variant.name != null && variant.name!.isNotEmpty)
                  ? variant.name!
                  : branch?.specName ?? '${schemaName}Variant$i';
          for (final prop in variant.properties) {
            fieldSpecNames
                .putIfAbsent(variantName, () => {})
                .add(prop.specName);
          }
        }
      }
    }
  }

  for (final entry in document.schemas.entries) {
    collectProperties(entry.key, entry.value);
  }

  // --- Pass 2: Convert, escape, make unique ---
  // Class names: spec name → Dart class name. Every spec name keeps its
  // natural converted name unless another one already claimed it (or it is a
  // reserved name): the later one gets a numeric suffix (`Foo2`), so the
  // result depends only on the order of the spec.
  final classNames = <String, String>{};
  final taken = <String>{...kReservedClassNames, ...reservedClassNames};
  final natural = {
    for (final specName in classSpecNames.keys)
      specName: toClassIdentifier(specName),
  };
  // Two classes also must not share a file: a model lives in the file named
  // after its class (`Ab2` and `AB2` would both be `ab2.dart`).
  final takenFiles = <String>{};
  bool claim(String name) {
    if (taken.contains(name) || takenFiles.contains(toSnakeCase(name))) {
      return false;
    }
    taken.add(name);
    takenFiles.add(toSnakeCase(name));
    return true;
  }

  // A name nobody else converts to wins over a suffix another name needs: the
  // first claim on a natural name is made before any suffix is picked.
  final deferred = <String>[];
  for (final entry in natural.entries) {
    if (claim(entry.value)) {
      classNames[entry.key] = entry.value;
    } else {
      deferred.add(entry.key);
    }
  }
  for (final specName in deferred) {
    final base = natural[specName]!;
    var n = 1;
    var candidate = base;
    while (!claim(candidate)) {
      n++;
      candidate = '$base$n';
    }
    classNames[specName] = candidate;
  }

  // Field names: schema → property → Dart field name, unique per class.
  final fieldNames = <String, Map<String, String>>{};
  fieldSpecNames.forEach((owner, props) {
    final propList = props.toList();
    final allocated = allocateUniqueNames([
      for (final prop in propList) toMemberIdentifier(prop),
    ], reserved: kReservedMemberNames);
    fieldNames[owner] = {
      for (var i = 0; i < propList.length; i++) propList[i]: allocated[i],
    };
  });

  return NameRegistry._internal(classNames, fieldNames);
}

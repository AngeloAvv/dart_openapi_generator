import '../decimal_type.dart';
import '../layout/one_of_plan.dart';
import '../model/schema_object.dart';
import '../model/spec_document.dart';
import 'discriminated_base.dart';
import 'local_documents.dart';
import 'operation_naming.dart';
import 'operation_parser.dart';
import 'ref_resolver.dart';
import 'schema_parser.dart';
import 'server_parser.dart';
import 'source_map.dart';
import 'version_validator.dart';

/// Top-level orchestrator that drives the full parse pipeline from raw spec
/// map → [SpecDocument].
///
/// Pipeline stages:
///   1. Extract top-level metadata (title, version, spec version, baseUrl).
///   2. Build [RefResolver] + [SchemaParser] + [OperationParser].
///   3. Resolve component schemas → [Map<String, SchemaObject>].
///   4. Parse operations (paths → [OperationItem] list), then those of
///      webhooks and callbacks, of which only the models are generated.
///   5. Parse security schemes → [Map<String, SecurityScheme>].
///   6. Assemble [SpecDocument].
///
/// Stateless across parses — create a new instance per parse or reuse freely.
final class OpenApiParser {
  const OpenApiParser();

  /// Parses a raw spec map (produced by [sniffSpec]) into a [SpecDocument].
  ///
  /// [rawMap] is the plain `Map<String, dynamic>` of the spec root.
  /// [sourceMap] is used to attach source locations to thrown exceptions.
  SpecDocument parse(
    Map<String, dynamic> rawMap,
    SourceMap sourceMap, {
    LocalDocuments? documents,
    DecimalType decimalType = DecimalType.decimal,
  }) {
    // --- (0) Validate spec version before doing anything else ---
    validateVersion(rawMap['openapi'] as String?, sourceMap);

    // --- (1) Extract top-level metadata ---
    final specVersion = rawMap['openapi'] as String? ?? '';
    final info = rawMap['info'] as Map? ?? {};
    final title = info['title'] as String? ?? '';

    // servers[0].url, variables substituted → baseUrl (empty without servers)
    final servers = parseServers(rawMap['servers']);
    final baseUrl = servers.isEmpty ? '' : servers.first.defaultUrl;

    // --- (2) Build parser stack ---
    final refResolver = RefResolver(rawMap, sourceMap, documents: documents);
    final componentNames = {
      for (final key
          in ((rawMap['components'] as Map?)?['schemas'] as Map? ?? const {})
              .keys)
        key.toString(),
    };
    final schemaParser = SchemaParser(
      sourceMap,
      refResolver,
      reservedNames: componentNames,
      decimalType: decimalType,
      specVersion: specVersion,
    );
    final operationParser = OperationParser(
      sourceMap,
      schemaParser,
      refResolver,
      componentNames: componentNames,
    );
    // The models of inline operation bodies are named after their operation:
    // no `$ref` pointer target may take such a name first.
    schemaParser.reserveClassNames(
      operationParser.inlineModelNames(
        Map<String, dynamic>.from(rawMap['paths'] as Map? ?? {}),
        specVersion,
      ),
    );

    // --- (3) Resolve component schemas ---
    final schemas = <String, dynamic>{};
    final componentsRaw = rawMap['components'] as Map? ?? {};
    final schemasRaw = componentsRaw['schemas'] as Map?;
    if (schemasRaw != null) {
      schemasRaw.forEach((key, value) {
        schemas[key.toString()] = value;
      });
    }

    refResolver.registerImports(schemas);

    // Eagerly resolve all component schemas so cycle detection runs now.
    final resolvedSchemas = <String, SchemaObject>{};
    final deprecatedSchemas = <String, String?>{};
    for (final entry in schemas.entries) {
      final pointer =
          '#/components/schemas/${_encodePointerSegment(entry.key)}';
      final value = entry.value;
      // Nothing is generated for a `false` schema, which holds no value.
      if ((value is Map || value == true) &&
          !refResolver.isNever(value, pointer)) {
        final raw = schemaParser.schemaMap(value, pointer);
        resolvedSchemas[entry.key] = schemaParser.parseWithName(
          raw,
          pointer,
          entry.key,
        );
        if (refResolver.deprecationOf(raw, pointer) case final deprecation?) {
          deprecatedSchemas[entry.key] = deprecation.description;
        }
      }
    }

    schemaParser.completeAllOf(resolvedSchemas);

    // A discriminated base extended through allOf is a union of its subtypes.
    final promoted = promoteDiscriminatedBases(
      resolvedSchemas,
      refResolver.componentDefinitions(schemas),
      sourceMap,
      schemaParser.extendsRef,
    );
    for (final MapEntry(key: name, value: schema) in promoted.entries) {
      // Operations resolve `$ref`s through the cache: they must get the
      // promoted base and the renamed subtypes too.
      if (!identical(resolvedSchemas[name], schema)) {
        refResolver.replaceComponent(name, schema);
      }
    }
    resolvedSchemas.addAll(promoted);

    // --- (4) Parse operations ---
    final paths = Map<String, dynamic>.from(rawMap['paths'] as Map? ?? {});
    final pathOperations = operationParser.parseOperations(
      paths,
      specVersion,
      documentSecurity: parseSecurity(rawMap['security']) ?? const [],
    );
    // Register inline (non-$ref) request/response body schemas so
    // ModelGenerator actually emits a file for them. Only "nameable" kinds
    // (Object/Enum/OneOf/AllOf) need a wrapper class — see [NameRegistry],
    // which registers class names for this exact same set of schemas under
    // the exact same computed names (shared via operation_naming.dart).
    void registerInlineBodySchema(String computedName, SchemaObject schema) {
      resolvedSchemas.putIfAbsent(computedName, () => schema);
    }

    void registerModels(List<OperationItem> operations) {
      for (final op in operations) {
        final base = op.baseName;
        for (final variant in op.requestVariants) {
          final requestSchema = variant.requestBody?.schema;
          if (requestSchema != null && _isNameableInlineSchema(requestSchema)) {
            registerInlineBodySchema(
              '$base${variant.requestBody!.suffix}Request',
              requestSchema,
            );
          }
        }
        for (final response in op.responses.values) {
          final responseSchema = response.schema;
          if (responseSchema != null &&
              _isNameableInlineSchema(responseSchema)) {
            registerInlineBodySchema(
              '$base${responseModelSuffix(response)}',
              responseSchema,
            );
          }
        }
      }

      // Register inline enums and unions hoisted from properties while
      // parsing. Inline bodies can contribute schemas too, so do this after
      // operations.
      for (final entry in schemaParser.hoistedSchemas.entries) {
        resolvedSchemas.putIfAbsent(entry.key, () => entry.value);
      }

      // Schemas reached through a `$ref` that is not a component schema
      // (`$defs`, a nested property) are generated like component schemas.
      for (final entry in refResolver.pointerSchemas.entries) {
        resolvedSchemas.putIfAbsent(entry.key, () => entry.value);
      }
    }

    registerModels(withOwnMultipartModels(pathOperations));

    // Webhooks and callbacks come once every other model is registered, so
    // that theirs never take the name of one.
    final receivedOperations = operationParser.parseReceivedOperations(
      paths,
      // The keyword exists from OpenAPI 3.1.
      specVersion.startsWith('3.0') ? null : rawMap['webhooks'],
      specVersion,
      {for (final op in pathOperations) op.baseName},
      () =>
          OneOfPlan.build(
            SpecDocument(
              specVersion: specVersion,
              title: title,
              baseUrl: baseUrl,
              schemas: resolvedSchemas,
              operations: pathOperations,
              securitySchemes: const {},
            ),
          ).synthesizedSpecNames.keys,
    );
    final operations = withOwnMultipartModels(
      pathOperations,
      received: receivedOperations,
    );
    registerModels([...operations, ...receivedOperations]);

    // A component importing a file is judged by its own chain, above.
    for (final entry in refResolver.pointerDeprecations.entries) {
      if (schemas.containsKey(entry.key)) continue;
      deprecatedSchemas[entry.key] = entry.value;
    }

    // --- (5) Parse security schemes ---
    final securitySchemesMap = <String, SecurityScheme>{};
    final schemesRaw = componentsRaw['securitySchemes'] as Map? ?? {};
    schemesRaw.forEach((key, value) {
      if (value is! Map) return;
      final name = key.toString();
      final schemeMap = Map<String, dynamic>.from(value);
      securitySchemesMap[name] = SecurityScheme(
        name: name,
        type: schemeMap['type'] as String? ?? '',
        scheme: schemeMap['scheme'] as String?,
        bearerFormat: schemeMap['bearerFormat'] as String?,
        location: schemeMap['in'] as String?,
        paramName: schemeMap['name'] as String?,
      );
    });

    // --- (6) Assemble ---
    // Last, with every schema parsed.
    final schemasWithShared = schemaParser.applyShared(resolvedSchemas);

    return SpecDocument(
      warnings: schemaParser.warnings.toList(),
      specVersion: specVersion,
      title: title,
      baseUrl: baseUrl,
      servers: servers,
      schemas: schemasWithShared,
      operations: operations,
      receivedOperations: receivedOperations,
      securitySchemes: securitySchemesMap,
      deprecatedSchemas: deprecatedSchemas,
    );
  }

  String _encodePointerSegment(String segment) =>
      segment.replaceAll('~', '~0').replaceAll('/', '~1');
}

/// Returns `true` for schemas that need their own generated class and are
/// truly inline (not a `$ref` to an existing named component — those already
/// have a name and are already registered under it).
bool _isNameableInlineSchema(SchemaObject schema) =>
    schema.name == null &&
    (schema is ObjectSchema ||
        schema is EnumSchema ||
        schema is OneOfSchema ||
        schema is AllOfSchema);

/// Wrapper that surfaces a parsed [SpecDocument] together with its
/// [SourceMap] for downstream phases that need source locations.
final class ParseResult {
  final SpecDocument document;
  final SourceMap sourceMap;

  const ParseResult(this.document, this.sourceMap);
}

/// Convenience top-level function used by [OpenApiBuilder] to run the full
/// pipeline and return a [ParseResult].
///
/// Throws [OpenApiParseException] on any validation or parse failure.
ParseResult parseSpec(
  Map<String, dynamic> rawMap,
  SourceMap sourceMap, {
  LocalDocuments? documents,
  DecimalType decimalType = DecimalType.decimal,
}) {
  final parser = const OpenApiParser();
  final document = parser.parse(
    rawMap,
    sourceMap,
    documents: documents,
    decimalType: decimalType,
  );
  return ParseResult(document, sourceMap);
}

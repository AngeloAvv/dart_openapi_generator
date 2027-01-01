import '../model/all_of_flattening.dart';
import '../model/media_type.dart';
import '../model/schema_object.dart';
import '../model/spec_document.dart';
import '../name_registry/name_converter.dart';

/// Derives the base name for an operation's inline request/response schemas.
///
/// Uses `operationId` if present; otherwise builds from HTTP method + path segments.
/// Path segments have leading slashes removed and `{param}` braces removed.
///
/// Examples:
///   operationId = 'getUser'   → 'GetUser'
///   method = 'get', path = '/users/{id}' → 'GetUsersId'
///
/// Shared by [buildNameRegistry] (name_registry.dart) and [OpenApiParser]
/// (openapi_parser.dart) so both agree on exactly the same computed name for
/// a given operation's inline body schema.
String operationBaseName(String? operationId, String method, String path) {
  // An operationId with no letter or digit (`@@@`) converts to nothing: the
  // operation is then named after its method and path.
  if (operationId != null) {
    final fromId = toPascalCase(operationId);
    if (fromId.isNotEmpty) return fromId;
  }
  final methodPart = toPascalCase(method);
  final pathParts =
      path
          .split('/')
          .where((s) => s.isNotEmpty)
          .map((s) => s.replaceAll(RegExp(r'[{}]'), ''))
          .where((s) => s.isNotEmpty)
          .map(toPascalCase)
          .join();
  return '$methodPart$pathParts';
}

/// Returns a human-readable suffix for a response schema name.
///
/// - `'200'`, `'201'` → `'Response'`
/// - `'default'`      → `'DefaultResponse'`
/// - Other numeric codes → `'Status${code}Response'` (prefixed to avoid
///   digit-leading Dart identifiers when the operation base name is empty)
String responseSuffix(String statusCode) {
  if (statusCode == '200' || statusCode == '201') return 'Response';
  if (statusCode == 'default') return 'DefaultResponse';
  return 'Status${statusCode}Response';
}

/// [responseSuffix] of [response], or the one the parser gave it to keep its
/// inline model apart from the one of another response.
String responseModelSuffix(ResponseObject response) =>
    response.modelSuffix ?? responseSuffix(response.statusCode);

/// Spec name of the model the request body of [op] is typed with: the
/// component name of a `$ref` schema, `<Base>Request` for an inline schema
/// that gets a class of its own, null otherwise (no body, an array or a
/// primitive, or a media type the generator does not type).
String? requestBodySchemaName(OperationItem op) {
  final schema = op.requestBody?.schema;
  if (schema == null) return null;
  if (schema.name != null) return schema.name;
  final nameable =
      schema is ObjectSchema ||
      schema is EnumSchema ||
      schema is OneOfSchema ||
      schema is AllOfSchema;
  if (!nameable) return null;
  return '${op.baseName}${op.requestBody!.suffix}Request';
}

/// Spec names of the models sent as a `multipart/form-data` body by at least
/// one operation of [document].
///
/// Their binary properties (`format: binary`, or a 3.1 `contentMediaType`)
/// are generated as `ApiMultipartFile`s: only a multipart body can carry a
/// file, so models never used that way keep the plain `String` they always
/// had.
Set<String> multipartBodySchemaNames(SpecDocument document) => {
  for (final operation in document.operations)
    for (final op in operation.requestVariants)
      if (op.requestBody?.kind == MediaTypeKind.multipart)
        if (requestBodySchemaName(op) case final name?) name,
};

/// The operations of [document] that use one of [names] other than as a
/// `multipart/form-data` body, keyed by name: in a JSON or url-encoded request
/// body or in a JSON response, directly or nested in another schema, or
/// nested in a multipart body (where it is sent as a JSON part).
///
/// A model sent as a multipart body has `ApiMultipartFile` fields, which no JSON
/// payload can carry: every use listed here breaks at runtime.
Map<String, List<String>> nonMultipartUses(
  Iterable<OperationItem> operations,
  Set<String> names,
) {
  final uses = <String, List<String>>{};
  for (final op in operations.expand((o) => o.requestVariants)) {
    final label = op.operationId ?? '${op.method.toUpperCase()} ${op.path}';
    final found = <String>{};
    final visited = <String>{};
    final visitedInstances = Set<SchemaObject>.identity();
    void walk(SchemaObject schema) {
      final name = schema.name;
      if (name != null) {
        if (names.contains(name)) found.add(name);
        // A wrapper (`allOf: [$ref]`) shares the name of the object it
        // references: only objects are deduplicated by name.
        if (schema is ObjectSchema && !visited.add(name)) return;
      }
      if (!visitedInstances.add(schema)) return;
      switch (schema) {
        case ObjectSchema(:final properties, :final additionalProperties):
          for (final property in properties) {
            walk(property.schema);
          }
          if (additionalProperties is SchemaObject) walk(additionalProperties);
        case ArraySchema(:final items):
          walk(items);
        case AllOfSchema(:final schemas):
          schemas.forEach(walk);
        case OneOfSchema(:final variants, :final shared):
          variants.forEach(walk);
          shared.forEach(walk);
        default:
      }
    }

    final body = op.requestBody?.schema;
    if (body != null) {
      if (op.requestBody!.kind == MediaTypeKind.multipart) {
        // The body itself is the multipart use; what it nests is not.
        final partsVisited = Set<SchemaObject>.identity();
        void parts(SchemaObject schema) {
          if (!partsVisited.add(schema)) return;
          switch (schema) {
            case ObjectSchema(:final properties):
              for (final property in properties) {
                walk(property.schema);
              }
            case AllOfSchema(:final schemas):
              schemas.forEach(parts);
            case OneOfSchema(:final shared):
              shared.forEach(parts);
            default:
          }
        }

        parts(body);
      } else {
        walk(body);
      }
    }
    for (final response in op.responses.values) {
      for (final r in [response, ...response.streams.values]) {
        if (r.schema case final schema?) walk(schema);
      }
    }
    for (final parameter in op.parameters) {
      walk(parameter.schema);
    }
    for (final name in found) {
      uses.putIfAbsent(name, () => []).add(label);
    }
  }
  return uses;
}

/// [operations] where a `multipart/form-data` body of a further media type
/// that is typed with a shared model of files gets a model of its own.
///
/// Binary properties of a multipart body are `ApiMultipartFile`s: a component
/// schema that is also used in a JSON body or response (see
/// [nonMultipartUses]) would turn them into fields no JSON payload can carry.
/// The body gets a copy of the schema named after it (`<Base><Suffix>Request`)
/// and the component keeps its plain types.
///
/// The uses of [received], the operations of webhooks and callbacks, count too.
List<OperationItem> withOwnMultipartModels(
  List<OperationItem> operations, {
  List<OperationItem> received = const [],
}) {
  bool hasFiles(SchemaObject schema) => switch (schema) {
    ObjectSchema(:final properties) => properties.any(
      (p) => isBinarySchema(p.schema),
    ),
    // Keywords beside a union it extends are part of it too.
    AllOfSchema() => flattenAllOf(
      schema,
    ).properties.values.any((p) => isBinarySchema(p.schema)),
    _ => false,
  };

  bool isFileModel(RequestBodyObject body) =>
      body.kind == MediaTypeKind.multipart &&
      body.schema != null &&
      body.schema!.name != null &&
      hasFiles(body.schema!);

  final candidates = <String>{
    for (final op in operations)
      for (final alternative in op.requestBody?.alternatives ?? const [])
        if (isFileModel(alternative)) alternative.schema!.name!,
  };
  if (candidates.isEmpty) return operations;
  final shared =
      nonMultipartUses([...operations, ...received], candidates).keys.toSet();
  if (shared.isEmpty) return operations;

  SchemaObject unnamed(SchemaObject schema) => switch (schema) {
    ObjectSchema() => ObjectSchema(
      description: schema.description,
      isNullable: schema.isNullable,
      properties: schema.properties,
      required: schema.required,
      additionalProperties: schema.additionalProperties,
      hasOpenPatterns: schema.hasOpenPatterns,
    ),
    AllOfSchema() => AllOfSchema(
      description: schema.description,
      isNullable: schema.isNullable,
      schemas: schema.schemas,
    ),
    _ => schema,
  };

  return [
    for (final op in operations)
      if (op.requestBody case final body?
          when body.alternatives.any(
            (a) => isFileModel(a) && shared.contains(a.schema!.name),
          ))
        op.withRequestBody(
          RequestBodyObject(
            description: body.description,
            required: body.required,
            mediaType: body.mediaType,
            schema: body.schema,
            encoding: body.encoding,
            suffix: body.suffix,
            alternatives: [
              for (final a in body.alternatives)
                if (isFileModel(a) && shared.contains(a.schema!.name))
                  RequestBodyObject(
                    description: a.description,
                    required: a.required,
                    mediaType: a.mediaType,
                    schema: unnamed(a.schema!),
                    encoding: a.encoding,
                    suffix: a.suffix,
                  )
                else
                  a,
            ],
          ),
        )
      else
        op,
  ];
}

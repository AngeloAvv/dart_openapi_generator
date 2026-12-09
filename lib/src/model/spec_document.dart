import 'package:meta/meta.dart';

import '../parser/operation_naming.dart';
import 'media_type.dart';
import 'schema_object.dart';

/// The primary output of the OpenAPI parser.
///
/// Represents a fully-parsed, `$ref`-free, frozen OpenAPI document.
/// Consumed by [ModelGenerator], [ServiceGenerator], and [AggregatorGenerator].
///
/// [specVersion] is the raw `openapi:` string from the spec (e.g., `"3.0.3"`).
/// [title] is `info.title`.
/// [baseUrl] is `servers[0].url` with the defaults of its variables
///   substituted; empty string when no servers block is present.
/// [servers] is every top-level `servers` entry.
/// [schemas] maps component name → resolved [SchemaObject] (from `components/schemas`).
/// [operations] is all parsed path+method combinations.
/// [securitySchemes] maps scheme name → [SecurityScheme] (from `components/securitySchemes`).
@immutable
final class SpecDocument {
  final String specVersion;
  final String title;
  final String baseUrl;
  final List<ServerObject> servers;
  final Map<String, SchemaObject> schemas;
  final List<OperationItem> operations;
  final Map<String, SecurityScheme> securitySchemes;

  const SpecDocument({
    required this.specVersion,
    required this.title,
    required this.baseUrl,
    this.servers = const [],
    required this.schemas,
    required this.operations,
    required this.securitySchemes,
  });
}

/// An OpenAPI Server Object.
///
/// [url] is the URL template; `{name}` placeholders stand for [variables].
@immutable
final class ServerObject {
  final String url;
  final String? description;
  final Map<String, ServerVariable> variables;

  const ServerObject({
    required this.url,
    this.description,
    this.variables = const {},
  });

  /// [url] with every declared variable replaced by its default value.
  String get defaultUrl => url.replaceAllMapped(
    RegExp(r'\{([^{}]+)\}'),
    (m) => variables[m[1]]?.defaultValue ?? m[0]!,
  );
}

/// An OpenAPI Server Variable Object.
///
/// [enumValues] is empty when the variable accepts any string.
@immutable
final class ServerVariable {
  final String defaultValue;
  final List<String> enumValues;
  final String? description;

  const ServerVariable({
    required this.defaultValue,
    this.enumValues = const [],
    this.description,
  });
}

/// One HTTP verb × path combination from the OpenAPI `paths` object.
///
/// [path] is the raw path template (e.g., `/users/{id}`).
/// [method] is the lowercase HTTP method (`get`, `post`, `put`, `patch`,
///   `delete`, `head`, `options`, `trace`) or any string from
///   `additionalOperations` (OpenAPI 3.2,).
/// [operationId] is the value of `operationId`; null when not specified.
/// [tags] is the list of tag strings on this operation.
/// [parameters] is the resolved parameter list (path + query + header + cookie).
/// [requestBody] is null for operations without a request body.
/// [responses] maps HTTP status code string (e.g., `"200"`, `"default"`) → [ResponseObject].
/// [security] is the effective security of the operation: its own `security`
///   when it declares one, the document-level one otherwise. The requirements
///   are alternatives; empty means no credentials are needed. An alternative
///   with no schemes (`{}`) makes the security optional.
/// [servers] is the `servers` that apply to this operation alone: its own,
///   else its path item's; empty when the top-level servers apply.
/// [additionalMethods] captures 3.2 `additionalOperations` extra verb strings for
///   this path item (stored as-is; empty for 3.0/3.1 specs).
/// [additionalMethodSecurity] maps each of [additionalMethods] to the effective
///   security of that operation (its own `security`, else the document's).
/// [additionalMethodServers] maps each of [additionalMethods] to the `servers`
///   that apply to that operation alone: its own, else its path item's; empty
///   when the top-level servers apply. Independent of [servers], which belong
///   to the standard verb.
@immutable
final class OperationItem {
  final String path;
  final String method;
  final String? operationId;
  final String? summary;
  final String? description;
  final List<String> tags;
  final List<ParameterObject> parameters;
  final RequestBodyObject? requestBody;
  final Map<String, ResponseObject> responses;
  final List<SecurityRequirement> security;
  final List<String> additionalMethods;
  final Map<String, List<SecurityRequirement>> additionalMethodSecurity;
  final List<ServerObject> servers;
  final Map<String, List<ServerObject>> additionalMethodServers;

  /// The unique base name of the operation's methods and inline schemas
  /// (`<base>Request`, `<base>Response`); null until the parser allocates it.
  final String? _baseName;

  /// What the generated code names this operation's inline schemas after.
  ///
  /// Derived from the `operationId`, or the method and path. Operations whose
  /// names convert alike (`$fetch` and `fetch`) get distinct ones: the parser
  /// allocates them in document order, so every consumer reads this one name.
  String get baseName =>
      _baseName ?? operationBaseName(operationId, method, path);

  const OperationItem({
    required this.path,
    required this.method,
    this.operationId,
    this.summary,
    this.description,
    required this.tags,
    required this.parameters,
    this.requestBody,
    required this.responses,
    required this.security,
    required this.additionalMethods,
    this.additionalMethodSecurity = const {},
    this.servers = const [],
    this.additionalMethodServers = const {},
    String? baseName,
  }) : _baseName = baseName;

  /// This operation with [requestBody] replaced.
  OperationItem withRequestBody(RequestBodyObject? requestBody) =>
      OperationItem(
        path: path,
        method: method,
        operationId: operationId,
        summary: summary,
        description: description,
        tags: tags,
        parameters: parameters,
        requestBody: requestBody,
        responses: responses,
        security: security,
        additionalMethods: additionalMethods,
        additionalMethodSecurity: additionalMethodSecurity,
        servers: servers,
        additionalMethodServers: additionalMethodServers,
        baseName: _baseName,
      );

  /// The operation itself, then one copy per alternative media type of its
  /// request body, each carrying that alternative as its [requestBody].
  List<OperationItem> get requestVariants => [
    this,
    for (final alternative in requestBody?.alternatives ?? const [])
      withRequestBody(alternative),
  ];
}

/// An OpenAPI Parameter Object.
///
/// [location] is `'path'`, `'query'`, `'header'`, `'cookie'`, or `'querystring'`
///   (the last is 3.2-only,).
/// [style] and [explode] are serialization hints used by the service generator.
/// [contentMediaType] is the media type of a parameter described by `content`
/// instead of `schema`: [schema] is then the one of that media type, and the
/// value is serialized for it rather than by [style] and [explode].
@immutable
final class ParameterObject {
  final String name;
  final String location;
  final String? description;
  final bool required;
  final SchemaObject schema;
  final String? style;
  final bool? explode;
  final String? contentMediaType;

  /// Whether a `query` value keeps the RFC 3986 reserved characters unencoded.
  final bool allowReserved;

  const ParameterObject({
    required this.name,
    required this.location,
    this.description,
    required this.required,
    required this.schema,
    this.style,
    this.explode,
    this.contentMediaType,
    this.allowReserved = false,
  });
}

/// An OpenAPI Request Body Object.
///
/// [mediaType] is the `content` key the generated method sends, chosen by
/// [selectMediaType]: JSON first, then `application/x-www-form-urlencoded`,
/// then `multipart/form-data`, otherwise the first declared media type. Null
/// when `content` is empty — or when the object is built in code with a
/// [schema] only, which then stands for JSON.
/// [schema] is the schema of [mediaType]. It is only parsed for the kinds the
/// generator types (JSON and the two form kinds); null otherwise, and null
/// when the media type declares no schema or an empty one.
/// [encoding] is the Encoding Object map of [mediaType], keyed by property
/// name; only meaningful for the two form kinds.
/// [alternatives] are the other media types of `content`, each as a body of
/// its own, identified by its [suffix] (`Multipart`, `Form`, `OctetStream`):
/// the generated client gets one more method per alternative. [suffix] is
/// empty for the primary body.
@immutable
final class RequestBodyObject {
  final String? description;
  final bool required;
  final String? mediaType;
  final SchemaObject? schema;
  final Map<String, EncodingObject> encoding;
  final List<RequestBodyObject> alternatives;
  final String suffix;

  const RequestBodyObject({
    this.description,
    required this.required,
    this.mediaType,
    this.schema,
    this.encoding = const {},
    this.alternatives = const [],
    this.suffix = '',
  });

  /// How [mediaType] is encoded; null when the body declares no content.
  MediaTypeKind? get kind => _kind(mediaType, schema);
}

/// An OpenAPI Encoding Object: how one property of a form body is serialized.
///
/// [contentType] is the media type of the part (`multipart/form-data`).
/// [style], [explode] and [allowReserved] are the serialization hints of an
/// `application/x-www-form-urlencoded` property.
/// [hasHeaders] records that per-part `headers` were declared; they are not
/// generated.
@immutable
final class EncodingObject {
  final String? contentType;
  final String? style;
  final bool? explode;
  final bool allowReserved;
  final bool hasHeaders;

  const EncodingObject({
    this.contentType,
    this.style,
    this.explode,
    this.allowReserved = false,
    this.hasHeaders = false,
  });
}

/// An OpenAPI Response Object for a single HTTP status code.
///
/// [statusCode] is the string key from the responses map (e.g., `"200"`,
///   `"204"`, `"default"`).
/// [mediaType] is the `content` key the generated method decodes, chosen by
///   [selectMediaType]; null for a response without content (a 204), or
///   when the object is built in code with a [schema] only, which then
///   stands for JSON.
/// [schema] is the schema of [mediaType] when it is a JSON media type; null
///   for other media types and for JSON without a schema.
@immutable
final class ResponseObject {
  final String statusCode;
  final String? description;
  final String? mediaType;
  final SchemaObject? schema;

  const ResponseObject({
    required this.statusCode,
    this.description,
    this.mediaType,
    this.schema,
  });

  /// How [mediaType] is decoded; null when the response has no content.
  MediaTypeKind? get kind => _kind(mediaType, schema);
}

/// An OpenAPI Security Requirement Object: the schemes that must all be
/// satisfied together, each with the scopes it needs.
///
/// [schemes] maps a scheme name (a key of `components/securitySchemes`) to its
/// scopes (empty for schemes that do not use them).
@immutable
final class SecurityRequirement {
  final Map<String, List<String>> schemes;

  const SecurityRequirement(this.schemes);
}

/// An OpenAPI Security Scheme Object (from `components/securitySchemes`).
///
/// [type] is `'http'`, `'apiKey'`, `'oauth2'`, or `'openIdConnect'`.
/// [scheme] is the HTTP auth scheme (e.g., `'bearer'`, `'basic'`); only
///   present for `type: http`.
/// [location] is where the API key is sent (`'header'` or `'query'`);
///   only present for `type: apiKey`.
/// [paramName] is the header/query parameter name; only present for `type: apiKey`.
@immutable
final class SecurityScheme {
  final String name;
  final String type;
  final String? scheme;
  final String? bearerFormat;
  final String? location;
  final String? paramName;

  const SecurityScheme({
    required this.name,
    required this.type,
    this.scheme,
    this.bearerFormat,
    this.location,
    this.paramName,
  });
}

MediaTypeKind? _kind(String? mediaType, SchemaObject? schema) =>
    mediaType != null
        ? classifyMediaType(mediaType)
        : schema != null
        ? MediaTypeKind.json
        : null;

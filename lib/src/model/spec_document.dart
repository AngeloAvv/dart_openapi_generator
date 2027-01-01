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
/// [receivedOperations] are those of `webhooks` and `callbacks`, which the API
///   calls on the client: only their models are generated.
/// [securitySchemes] maps scheme name → [SecurityScheme] (from `components/securitySchemes`).
@immutable
final class SpecDocument {
  final String specVersion;
  final String title;
  final String baseUrl;
  final List<ServerObject> servers;
  final Map<String, SchemaObject> schemas;
  final List<OperationItem> operations;
  final List<OperationItem> receivedOperations;
  final Map<String, SecurityScheme> securitySchemes;

  /// The component schemas declared `deprecated`, by name, with their
  /// `description`.
  final Map<String, String?> deprecatedSchemas;

  /// What the parser could not represent, for the build log.
  final List<String> warnings;

  const SpecDocument({
    required this.specVersion,
    required this.title,
    required this.baseUrl,
    this.servers = const [],
    required this.schemas,
    required this.operations,
    this.receivedOperations = const [],
    required this.securitySchemes,
    this.deprecatedSchemas = const {},
    this.warnings = const [],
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
///   `delete`, `head`, `options`, `trace`), or, in OpenAPI 3.2, `query` or a
///   lowercased key of `additionalOperations`.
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
  final List<ServerObject> servers;
  final bool deprecated;

  /// The pointers a link can name the operation by: where it is declared, and
  /// its place under `paths`, which differs when the Path Item is a `$ref`.
  final Set<String> locations;

  /// What the method of a [responseVariants] copy adds to the name of the
  /// operation; empty for the operation itself.
  final String responseSuffix;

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
    this.servers = const [],
    this.deprecated = false,
    this.locations = const {},
    this.responseSuffix = '',
    String? baseName,
  }) : _baseName = baseName;

  /// This operation with [requestBody] replaced.
  OperationItem withRequestBody(RequestBodyObject? requestBody) =>
      _copy(requestBody, responses, responseSuffix);

  /// One copy per stream the response [primary] can also be read as, each with
  /// that alternative in its place.
  List<OperationItem> responseVariants(ResponseObject primary) => [
    for (final MapEntry(:key, :value) in primary.streams.entries)
      _copy(requestBody, {
        for (final MapEntry(key: code, value: response) in responses.entries)
          code: identical(response, primary) ? value : response,
      }, key),
  ];

  OperationItem _copy(
    RequestBodyObject? requestBody,
    Map<String, ResponseObject> responses,
    String responseSuffix,
  ) => OperationItem(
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
    servers: servers,
    deprecated: deprecated,
    locations: locations,
    responseSuffix: responseSuffix,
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

  /// Whether `nullable: true` is written next to the `$ref` of the schema, so
  /// that even a [required] parameter takes `null`.
  final bool isNullable;

  /// Whether the parameter, or its schema, is declared `deprecated`.
  final bool deprecated;

  /// The `description` of the deprecated schema that deprecates it.
  final String? deprecationReason;

  /// The `default` of the schema of the parameter.
  final Object? defaultValue;

  /// Whether the parameter always has a value to send: a `null` one is left
  /// out of the request.
  bool get isAlwaysSent => required && !isNullable;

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
    this.isNullable = false,
    this.deprecated = false,
    this.deprecationReason,
    this.defaultValue,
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
/// generator types (JSON, including a range such as `*/*` whose schema is not
/// binary, and the two form kinds); null otherwise. A JSON media type without
/// a schema has the schema of any value, a form one without it null.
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
  final SchemaObject? _schema;
  SchemaObject? get schema => _schema ?? _anyJson(mediaType);
  final Map<String, EncodingObject> encoding;
  final List<RequestBodyObject> alternatives;
  final String suffix;

  const RequestBodyObject({
    this.description,
    required this.required,
    this.mediaType,
    SchemaObject? schema,
    this.encoding = const {},
    this.alternatives = const [],
    this.suffix = '',
  }) : _schema = schema;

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

/// An OpenAPI Header Object of a response.
///
/// [schema] is null for a header described by `content`, whose value stays
/// the text that was sent.
@immutable
final class HeaderObject {
  final String name;
  final String? description;
  final bool required;
  final bool deprecated;
  final SchemaObject? schema;

  const HeaderObject({
    required this.name,
    this.description,
    this.required = false,
    this.deprecated = false,
    this.schema,
  });
}

/// An OpenAPI Link Object of a response: an operation that can be called with
/// values of the exchange.
///
/// The target is [operationId], or [operationRef], whose location in the
/// document that declares the link is [target] (see
/// [OperationItem.locations]); null when it is remote.
/// [parameters] maps the parameters of the target to a constant or a runtime
/// expression (`$response.body#/id`), and [requestBody] is the same for its
/// body; [hasRequestBody] tells an explicit `null` from no body.
@immutable
final class LinkObject {
  final String name;
  final String? description;
  final String? operationId;
  final String? operationRef;
  final String? target;
  final Map<String, Object?> parameters;
  final Object? requestBody;
  final bool hasRequestBody;

  const LinkObject({
    required this.name,
    this.description,
    this.operationId,
    this.operationRef,
    this.target,
    this.parameters = const {},
    this.requestBody,
    this.hasRequestBody = false,
  });
}

/// How the body of a response is read as a stream of items.
///
/// [isText] tells an item that is the received text itself (the line, or the
/// `data` of the event) from one that is JSON.
/// [events] tells the type of the `data` of an event by its name, when the
/// events of a server-sent stream declare several: the item is then the union
/// of these.
/// [mixedData] records that they do and nothing tells which one an event has:
/// the `data` is then left as text.
@immutable
final class StreamObject {
  final StreamFormat format;
  final bool isText;
  final EventTypes? events;
  final bool mixedData;

  const StreamObject({
    required this.format,
    this.isText = false,
    this.events,
    this.mixedData = false,
  });
}

/// Which variant of the union of its `data` an event has.
///
/// [byName] maps the name of an event to the index of its variant, [other] is
/// the one of any other event, and [texts] are the variants that are the
/// received text rather than JSON. [nullables] are those that can be the JSON
/// `null`.
/// [isGuessed] when some events may have one of several variants, all of them
/// JSON: an event not in [byName] is then decoded by the union itself.
@immutable
final class EventTypes {
  final Map<String, int> byName;
  final int? other;
  final Set<int> texts;
  final Set<int> nullables;
  final bool isGuessed;

  const EventTypes({
    required this.byName,
    this.other,
    this.texts = const {},
    this.nullables = const {},
    this.isGuessed = false,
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
/// [schema] is the schema of [mediaType] when it is a JSON media type, or a
///   range such as `*/*` whose schema is not binary; null for other media
///   types. A JSON media type without a schema has the schema of any value. For
///   a streamed body it is always an array, of the items of the [stream].
/// [stream] is set when the media type is a sequential one or declares an
///   `itemSchema`.
/// [streams] are the other media types of `content` that are streamed, each as
///   a response of its own, by the suffix of its method (`EventStream`).
/// [unusedStreams] are the media types that declare an `itemSchema` and cannot
///   be read as a stream.
@immutable
final class ResponseObject {
  final String statusCode;
  final String? description;
  final String? mediaType;
  final SchemaObject? _schema;
  SchemaObject? get schema => _schema ?? _anyJson(mediaType);
  final StreamObject? stream;
  final Map<String, ResponseObject> streams;
  final List<String> unusedStreams;

  /// The declared headers, without `Content-Type` (the specification ignores
  /// it).
  final List<HeaderObject> headers;

  final List<LinkObject> links;

  /// What follows the operation name in the name of an inline model of this
  /// response; null for the one [statusCode] gives.
  final String? modelSuffix;

  const ResponseObject({
    required this.statusCode,
    this.description,
    this.mediaType,
    SchemaObject? schema,
    this.stream,
    this.streams = const {},
    this.unusedStreams = const [],
    this.headers = const [],
    this.links = const [],
    this.modelSuffix,
  }) : _schema = schema;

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

/// The schema of a JSON media type that declares none: any value.
SchemaObject? _anyJson(String? mediaType) =>
    mediaType != null && classifyMediaType(mediaType) == MediaTypeKind.json
        ? const AnySchema()
        : null;

MediaTypeKind? _kind(String? mediaType, SchemaObject? schema) =>
    mediaType != null
        // The parser only keeps the schema of a range that is JSON.
        ? isJsonRange(mediaType) && schema != null
            ? MediaTypeKind.json
            : classifyMediaType(mediaType)
        : schema != null
        ? MediaTypeKind.json
        : null;

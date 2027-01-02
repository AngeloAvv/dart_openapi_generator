# dart_openapi_generator

[![pub](https://img.shields.io/pub/v/dart_openapi_generator.svg)](https://pub.dev/packages/dart_openapi_generator)

A native-Dart `build_runner` builder that reads a local OpenAPI 3.x spec and generates model classes and API service classes that send their requests through Dio or `package:http`. No Mustache templates. Generated code looks like hand-written Dart.

Add as a **dev dependency** only — it is never in your app's runtime dependency tree.

## Documentation

Full documentation at **[docs.page/angeloavv/dart_openapi_generator](https://docs.page/angeloavv/dart_openapi_generator)**.

## How it works

1. `build_runner` invokes the `dartOpenApiBuilder` factory once, synchronously — before it freezes its asset graph for the invocation.
2. The factory reads `input_spec`/`output_dir` and other options from your `build.yaml`, loads the spec from disk (local files only — no HTTPS), and runs the full pipeline: parse into an internal document model (schemas, operations, security schemes), then `ModelGenerator`, `ServiceGenerator`, `AggregatorGenerator` emit Dart source, formatted with `dart_style`.
3. The resulting `Builder` instance's `buildExtensions` declares the real, per-project list of output files computed in step 2 — so build_runner tracks every generated file in its asset graph from the start.
4. `build()` tracks the spec and its local references through the build step, regenerates if an input changed, and writes the declared files with `buildStep.writeAsString`. Downstream builders can resolve them in the same pass.

Caching and cleanup of stale outputs are handled by build_runner's own incremental engine and `--delete-conflicting-outputs` — nothing to configure. See `HANDOVER-single-pass-build.md` for the full incident writeup behind this design.

## Installation

```yaml
# pubspec.yaml
dependencies:
  dio: ^5.5.0 # or http: ^1.5.0, with `http_client: http`

dev_dependencies:
  dart_openapi_generator: ^0.9.0
  build_runner: ^2.4.0
```

## Setup

Configure the builder in your project's `build.yaml`:

```yaml
# build.yaml
targets:
  $default:
    builders:
      dart_openapi_generator:
        options:
          input_spec: "openapi/my_api.yaml"
          output_dir: "lib/generated"
          client_name: "MyApiClient"
```

Run generation:

```sh
dart run build_runner build
```

Or watch for changes:

```sh
dart run build_runner watch
```

### Splitting a spec across files

Each `$ref` resolves relative to the file containing it. For example, in
`openapi/my_api.yaml` you can import a whole path item and a single schema.

```yaml
paths:
  /users:
    $ref: './paths/users.yaml'
components:
  schemas:
    User:
      $ref: './schemas/people.json#/User'
```

Inside `paths/users.yaml`, use `../schemas/people.json#/User` to reach the same
model. A reference starting with `#/` stays in the current file. HTTP and
HTTPS references fail the build.

For `watch`, keep the files in the package's target sources. A directory such
as `tool/openapi/` is included by default. For the `openapi/` directory above,
include `openapi/**` in your target's `sources` alongside your other source
patterns. Keep `$package$` and `lib/**` in that list. Restart `watch` when a
change adds a new output file, since the builder declares output paths at startup.

## Configuration reference

All parameters are set in the `options:` block of your `build.yaml` (see [Setup](#setup)).

| Option | Type | Default | Description |
|-----------|------|---------|-------------|
| `input_spec` | `String` | required | Local spec file path, relative to package root. No remote/HTTPS spec URLs. |
| `output_dir` | `String` | required | Directory for generated files, relative to package root. The barrel file is named after this path's last segment — see [Generated output structure](#generated-output-structure). |
| `client_name` | `String` | `'ApiClient'` | Name of the generated aggregator class |
| `date_time_converter` | `String` | `'iso8601'` | `'iso8601'` → ISO 8601 strings; `'timestamp'` → milliseconds since epoch |
| `uuid_type` | `String` | `'uuid_value'` | Dart type of `format: uuid`. `'uuid_value'` → `UuidValue` from `package:uuid` (add `uuid: ^4.5.0` to your dependencies); `'string'` → `String`. A spec that uses the format without the package fails the build with the fix to apply |
| `decimal_type` | `String` | `'decimal'` | Dart type of `format: decimal`, on `type: string` and `type: number`. `'decimal'` → `Decimal` from `package:decimal` (add `decimal: ^3` to your dependencies); `'string'` → `String` (`double` for `type: number`, or `num` for typed inline map values and extra values in models they reach). Same dependency check as `uuid_type` |
| `date_type` | `String` | `'date_time'` | Dart type of `format: date`. `'date_time'` → a `DateTime` at UTC midnight, written as `yyyy-MM-dd`; `'string'` → a `String`. `date_time_converter` only applies to `date-time` |
| `http_client` | `String` | `'dio'` | What the requests are sent through: `'dio'` or `'http'` (`package:http`). Add the package to your dependencies: the build fails without it — see [HTTP transport](https://docs.page/angeloavv/dart_openapi_generator/advanced#http-transport) |
| `model_class_modifier` | `String` | `'final'` | Class modifier on generated models. `'none'` drops it so models can be mocked — see [Testing](https://docs.page/angeloavv/dart_openapi_generator/advanced#testing) |
| `unknown_discriminator` | `String` | `'strict'` | What `fromJson` does with a discriminator value the `oneOf` has no variant for. `'strict'` throws an `ArgumentError`; `'lenient'` returns the union's generated `Unknown<Name>` variant, which keeps the raw payload — see [Unknown variants](https://docs.page/angeloavv/dart_openapi_generator/generated-code#unknown-variants) |
| `lenient_unions` | `List<String>` | `[]` | Schema names of the `oneOf` unions that are lenient, even when `unknown_discriminator` is `'strict'`. A name that is not a `oneOf` with a `discriminator` fails the build |
| `debug_logging` | `bool` | `false` | Log every file prepared |

Why `build.yaml` and not a Dart annotation: `input_spec`/`output_dir` must be readable **synchronously**, in the builder factory, before build_runner freezes its asset graph — annotation resolution requires a build already in progress, so it can't run early enough. See [How it works](#how-it-works).

## Generated output structure

Given `output_dir: 'lib/generated'`, the builder writes:

```
lib/generated/
  generated.dart          # barrel — exports everything below, named after output_dir's last segment
  api_client.dart         # aggregator class with one field per tag + auth factories
  api_response.dart       # ApiResponse<T>, returned by the WithResponse methods
  api_exception.dart      # ApiException and its subclasses
  api_server_sent_event.dart # ApiServerSentEvent<T>, the items of an event stream
  api_transport.dart      # ApiTransport, ApiInterceptor, ApiCancelToken, ApiMultipartFile, ...
  dio_transport.dart      # DioTransport, the only file that imports Dio (http_transport.dart with `http_client: http`)
  models/
    user.dart             # one file per OpenAPI component schema
    user_role.dart
    ...
  services/
    users_api.dart        # one file per tag (or 'default_api.dart' for untagged ops)
    auth_api.dart
    ...
```

The barrel file's name is derived from `output_dir`'s last path segment, not hardcoded — this keeps multiple generated clients in the same app collision-free. For example, `output_dir: "lib/services/network/petstore_client"` produces `lib/services/network/petstore_client/petstore_client.dart`, not `generated.dart`.

## Generated model classes

Each `object` schema in `components/schemas` becomes a `final class` with:

- `final` fields for every property (nullable or non-nullable based on the `required` list)
- Named constructor (`const` when all fields are primitives or enums with no `DateTime` / `List` / `Map`; the generated `additionalProperties` of a model that does not declare it does not count)
- `factory fromJson(Map<String, dynamic> json)` — throws `ArgumentError` for missing required fields
- `Map<String, dynamic> toJson()`
- `copyWith(...)` — nullable fields use an `_Undefined` sentinel to distinguish `null` from "not provided"
- `operator ==` and `hashCode` — list fields use element-by-element comparison; map fields use key-by-key comparison

Example (from the example project's `User` schema):

```dart
final class User {
  final String email;
  final String id;
  final String name;
  final UserRole? role;
  final DateTime? createdAt;

  User({
    required this.email,
    required this.id,
    required this.name,
    this.role,
    this.createdAt,
  });

  factory User.fromJson(Map<String, dynamic> json) => User(
        email: json['email'] == null
            ? (throw ArgumentError.notNull('User.email'))
            : json['email'] as String,
        // ...
      );

  Map<String, dynamic> toJson() => {
        'email': email,
        // ...
        if (role != null) 'role': role!.toJson(),
      };

  User copyWith({String? email, /* ... */}) => User(/* ... */);

  @override
  bool operator ==(Object other) => /* ... */;

  @override
  int get hashCode => Object.hash(/* ... */);
}
```

### Other schema kinds

| OpenAPI schema | Generated output |
|----------------|-----------------|
| `type: object` | `final class` with the members above |
| `type: string/integer/number/boolean` (top-level) | `typedef Name = DartType;` |
| `type: array` (top-level) | `typedef Name = List<ItemType>;` |
| `enum` | Dart `enum` with `static Name fromJson(T v)` and `T toJson()` methods |
| `allOf` | Flat-merged `final class` (properties from all `object` members combined, through any depth of inheritance) |
| `properties` / `required` / `allOf` beside `oneOf` or `anyOf` | Combined with every object variant (`PetCat`), with getters on the sealed class for the shared properties |
| `oneOf` | `sealed class` parent; each `$ref` branch stays a standalone class that `implements` it, declared in the same file as the parent. With a `discriminator`, `fromJson` dispatches via switch expression; without one, it tries each variant in turn |
| `anyOf` | Same as `oneOf`. `{type: 'null'}` branches make the result nullable, so `anyOf: [{$ref: Foo}, {type: 'null'}]` is a nullable `Foo`. A union of `integer` and `number` (`int \| float`) is a `num` |
| `additionalProperties` | `Map<String, V>` field named `additionalProperties` |

## Generated service classes

Each OpenAPI tag produces one class. Operations within a tag are sorted alphabetically by derived method name. Untagged operations go into `DefaultApi`.

Each method receives:

- Path parameters as positional required arguments (in path-template order)
- Required request body as a positional required argument named `body` (optional body → named `body`), typed and encoded according to its media type — see [Request and response media types](#request-and-response-media-types)
- Query parameters as named arguments (`required` or optional matching the spec)
- Header parameters as named arguments typed from their schema (`int?`, an enum, `List<int>?`, ...). `Accept`, `Content-Type` and `Authorization` are always optional: omitted, the media type and the auth interceptor set them; passed, the value wins
- Override parameters: `cancelToken`, `headers`, `extra`, `validateStatus`
- `onSendProgress` (omitted for GET, HEAD, DELETE, OPTIONS)
- `onReceiveProgress` (omitted for HEAD and DELETE)

Return types are derived from the 2xx responses, the primary one first (`200` preferred, then `201`, then the lowest 2xx code, `2XX` included): the type is nullable when one of them has no body, and `Object?` when they differ. A JSON media type without a schema is an `Object?`, and so is `schema: {}`. A `*/*` or `application/*` range with a schema that is not binary is JSON. When no 2xx response is declared, the `default` response is used; when one is, `default` only describes the other codes. Operations with neither return `Future<void>`. A JSON response is decoded into its type; a sequential one (`text/event-stream`, JSON Lines, ...) is a [`Stream`](#streaming-responses), a `text/*` or XML response is returned as a `String`, any other media type as a `Uint8List`.

Example (from the example project):

```dart
class UsersApi {
  final ApiTransport _transport;
  const UsersApi(this._transport);

  Future<User> createUser(
    User body, {
    ApiCancelToken? cancelToken,
    Map<String, dynamic>? headers,
    Map<String, dynamic>? extra,
    ApiValidateStatus? validateStatus,
    ApiProgressCallback? onSendProgress,
    ApiProgressCallback? onReceiveProgress,
  }) async { /* ... */ }

  Future<List<User>> listUsers({
    int? page,
    ApiCancelToken? cancelToken,
    // ...
  }) async { /* ... */ }
}
```

Cookie parameters are typed named arguments like header parameters, sent together in one `Cookie` header in the `form` style, with values percent-encoded. A `Cookie` entry in the `headers` argument replaces it. Browsers do not let scripts set the `Cookie` header, so they are not sent on Flutter web. A cookie `apiKey` security scheme generates no auth helper.

### Streaming responses

Server-sent events and JSON sequences are a `Stream`, typed from `itemSchema` and read as it arrives:

```dart
final subscription = client.chat.streamMessages().listen((event) {
  print('${event.event} ${event.id}: ${event.data.text}');
});
// Closes the connection; so does cancelling the `cancelToken` argument.
await subscription.cancel();
```

See [Streamed responses](https://docs.page/angeloavv/dart_openapi_generator/generated-code#streamed-responses).

### Responses and errors

Each method has a `WithResponse` twin with the same parameters, which also returns the status code and the headers:

```dart
final response = await client.users.listUsersWithResponse();
response.data;                     // List<User>
response.statusCode;               // 200
response.headers['etag'];          // names are lower-case
response.typedHeaders.xTotalCount; // int?, a declared header
```

Both methods decode by the actual status and have the same type: when the declared `2xx` responses have different types it is `Object?`, and `X?` when one of them has no body. Only an operation that declares headers has `typedHeaders`.

Methods throw the sealed `ApiException`, never a Dio type:

```dart
try {
  await client.categories.getCategory('id');
} on GetCategory404Exception catch (e) {
  print(e.body.message);      // the typed error body
} on ApiResponseException catch (e) {
  print('${e.statusCode}: ${e.rawBody}');
} on ApiDecodingException catch (e) {
  print('${e.statusCode}: ${e.cause}'); // a successful body that does not fit
} on ApiTransportException catch (e) {
  print(e.kind);              // no usable response: timeout, connection, ...
}
```

When a rejected response arrives but its typed body cannot be decoded, a plain `ApiResponseException` is thrown. A successful body that does not decode, or a mandatory one that is missing, is an `ApiDecodingException` with `statusCode`, `headers` and `rawBody`, and so is an item of a stream. A response that the HTTP client cannot read at all (malformed JSON, for example) is an `ApiTransportException` of kind `unknown`. What failed, usually a `DioException`, is kept as `cause`.

### Request and response media types

When a request body declares several media types, the generated method uses the first JSON one (`application/json`, with parameters such as `; charset=utf-8`, or any `*/*+json`), then `application/x-www-form-urlencoded`, then `multipart/form-data`, otherwise the first one declared; a range (`*/*`, `image/*`) only when nothing else is declared. Responses follow the same rule. Every other media type of the body gets a variant method with a suffix and its own typed `body`: `createItem`, `createItemMultipart`, `createItemForm`, `createItemOctetStream`.

| Media type | Generated method |
|------------|------------------|
| JSON | `body` typed with its model, sent as `body.toJson()`. A media type other than plain `application/json` is set as `contentType`. |
| `application/x-www-form-urlencoded` | `body` typed with its model, sent as an `ApiFormBody` of `body.toJson()`. Null fields are omitted, booleans are `true`/`false`, dates and enums use their `toJson()` value, arrays repeat the field (`tags=a&tags=b`, or joined as `csv`/`ssv`/`pipes` per the spec's `style`/`explode`), objects use bracket notation (`deepObject`). |
| `multipart/form-data` | `body` typed with its model; one part per property. `format: binary` (3.0) and `contentMediaType` (3.1) properties are `ApiMultipartFile`s on the model, which can be sent more than once; objects are `application/json` parts; `encoding.contentType` is honoured. |
| `*/*`, `application/*` with a schema that is not binary | As JSON, sent as `application/json`. Beside a JSON media type, as anything else. |
| anything else (`application/octet-stream`, `text/plain`, `image/*`, ...) | `Object body` sent as it is, with a `String contentType` parameter defaulting to the spec's media type (required for a range such as `image/*`). |

A multipart request can be sent again as it is, by an `ApiInterceptor` that retries it for example. Only an interceptor of Dio itself has to copy its `FormData` first — see [Native Dio interceptors](https://docs.page/angeloavv/dart_openapi_generator/advanced#native-dio-interceptors).

Every construct the generator cannot encode as the spec describes it is reported as a build warning naming the operation and the media type: nothing is dropped silently.

## Generated aggregator class

The aggregator class (named by `client_name`) holds the transport its requests go through and one `late final` field per tag pointing to the corresponding service class.

```dart
class MyApiClient {
  final ApiTransport _transport;
  static const String _defaultBaseUrl = 'https://api.example.com/v1';
  static const List<String> servers = ['https://api.example.com/v1'];

  late final UsersApi users = UsersApi(_transport);
  // ... one field per tag

  MyApiClient({
    ApiTransport? transport,
    String? baseUrl,
    List<ApiInterceptor>? interceptors,
    Duration connectTimeout = const Duration(seconds: 30),
    Duration receiveTimeout = const Duration(seconds: 30),
  }) : /* initializes _transport */;
}
```

### HTTP transport

The services build an `ApiRequest` and hand it to an `ApiTransport`. `DioTransport` translates it for Dio, and is the only generated code that imports it. Pass your own `Dio`, with its options, interceptors and adapter, through it:

```dart
final client = MyApiClient(
  transport: DioTransport(dio),
  interceptors: [
    ApiInterceptor.from((request, next) async {
      final response = await next(request.withHeader('X-Trace', traceId));
      print('${request.method} ${response.uri}: ${response.statusCode}');
      return response;
    }),
  ],
);
```

With `http_client: http` the transport is an `HttpTransport(client, baseUrl: ...)` instead, for any `Client` of `package:http`.

See [HTTP transport](https://docs.page/angeloavv/dart_openapi_generator/advanced#http-transport) for interceptors that retry and for transports of your own.

### Auth helper factories

Static factory methods are generated from `components/securitySchemes`. Each method returns an `ApiInterceptor` that you pass via the `interceptors` constructor parameter. An interceptor only adds credentials to the operations that require its scheme: the operation's `security` (or the document's, when it has none) is honoured, and `security: []` sends no credentials. See [Authentication](docs/advanced.mdx).

| Scheme type | Generated factory | Signature |
|-------------|------------------|-----------|
| `http` + `scheme: bearer` | `bearerAuth` | `static ApiInterceptor bearerAuth(String token, {String scheme = 'bearer'})` |
| `http` + `scheme: basic` | `basicAuth` | `static ApiInterceptor basicAuth(String username, String password, {String scheme = 'basic'})` |
| `apiKey` + `in: header` | `apiKeyAuth` | `static ApiInterceptor apiKeyAuth(String apiKey, {String headerName = 'X-Api-Key', String scheme = 'apiKey'})` |
| `oauth2` / `openIdConnect` | `oauth2Auth` | `static ApiInterceptor oauth2Auth(Future<String> Function(List<String> scopes) tokenProvider, {String scheme = 'oauth'})` |
| `apiKey` + `in: query` | `apiKeyQueryAuth` | `static ApiInterceptor apiKeyQueryAuth(String apiKey, {String paramName = 'api_key', String scheme = 'apiKey'})` |

The `scheme` defaults above are examples: the generated default is the name of the first scheme of that kind in `components/securitySchemes` (a scheme named `bearerAuth` gives `scheme = 'bearerAuth'`). An explicit `scheme` must match a scheme name exactly, otherwise the interceptor sends no credentials.

```dart
final client = MyApiClient(
  interceptors: [
    MyApiClient.bearerAuth('your-token'),
  ],
);
```

## Supported OpenAPI features

| Feature | Support |
|---------|---------|
| OpenAPI version | 3.x only (3.0, 3.1, 3.2). Version 2 (Swagger) is rejected. |
| Spec formats | YAML and JSON |
| Spec sources | Local file only — no remote/HTTPS spec URLs |
| `$ref` | Local YAML and JSON files, including chains and JSON Pointers, for schemas, parameters, request bodies, responses, headers, callbacks, links and path items. See [Splitting a spec across files](#splitting-a-spec-across-files) |
| Names | Any spec name becomes a valid, unique Dart identifier: non-identifier characters (`.`, `@`, `$`, ...) separate words, a leading digit is prefixed, collisions (with each other, with generated members, with Dart core types or with generated classes and files) get a numeric suffix or a trailing `_`; models and services do not import `package:dio`, so its exports (`Response`, `Options`, ...) never collide with a schema; wire names are kept |
| Primitive types | `string`, `integer`, `number`, `boolean` |
| Formats | `date-time` → `DateTime` (via `date_time_converter`); `uuid` → `UuidValue` (via `uuid_type`); `decimal` → `Decimal` (via `decimal_type`); `date` → `DateTime` at UTC midnight (via `date_type`); `uri` and `uri-reference` → `Uri`; `byte`, or a `contentEncoding` of `base64` or `base64url` → `Uint8List`, encoded and decoded by the client; in a `multipart/form-data` body, `binary` (3.0) and `contentMediaType` (3.1) → `ApiMultipartFile`; all other formats ignored |
| `type: null` | Parsed as `NullSchema`; top-level null schemas produce no file; as a response the method returns `Future<void>`, as a JSON request body it sends `null` |
| `nullable: true` (3.0) | Supported |
| `type: [T, 'null']` (3.1) | Supported |
| `type: [A, B]` (3.1) | A union of the types, as with `anyOf` |
| `const` | Without `type`, typed after its value; documented on the field, not enforced |
| Mixed nullable styles | Rejected with a parse error |
| `readOnly` / `writeOnly` | Supported: one class; a `readOnly` property is optional in the constructor and left out of `toJson` and of multipart bodies, a `writeOnly` one is optional in `fromJson` and stays required in the constructor when the spec requires it; flags are read through a `$ref` too |
| `enum` | Supported for `string`, `integer`, `number`, `boolean`; the type is taken from `type` (or its non-null member) or inferred from the values; `null` makes it nullable; mixed value types are rejected |
| `object` with `properties` | Supported |
| `object` with `additionalProperties` | Supported (bool or typed schema) |
| `patternProperties` (3.1+) | `Map<String, T>`, with the type the pattern schemas and a typed `additionalProperties` share, or a union of them; the patterns are not enforced |
| Implicit object (no `type`, with `properties`, `additionalProperties`, `patternProperties` or `required`) | Treated as `object` |
| Untyped schema (`{}`, or only `title`, `description` or `not`) | `Object?`, passed through unchanged |
| `array` with `items` | Supported |
| `array` without `items` (3.1+) | `List<Object?>`; OpenAPI 3.0 requires `items` |
| `prefixItems` tuple (3.1+) | `List<T>` when every element it allows (positions, plus `items` or a `maxItems` that rules out trailing ones) has the same type, otherwise `List<Object?>`; position types are documented, not validated |
| `allOf` | Flat merge of all `object` members, recursively through members that are `allOf` themselves; a member that is not an object (e.g. a `oneOf`) is reported as a warning |
| `discriminator` on an `allOf` base | The base becomes a sealed class over every subtype extending it; `fromJson` dispatches on the discriminator (schema names, plus the `mapping` keys) |
| Boolean schemas | `true` is `Object?`; a `false` property or union branch is left out, and `false` where a value is needed fails the build |
| `description` / `title` | Doc comments on classes, enums, typedefs, unions and fields |
| `default` | A property that is not `required` and whose default can be written as a Dart constant (`String`, `bool`, numbers, enums, lists and maps) is non-nullable and takes it in the constructor and in `fromJson`; other defaults are applied by `fromJson` only. Optional query, header and cookie parameters take a constant default |
| `deprecated` | `@Deprecated` on service methods, parameters, response headers, component schemas and fields, with the first paragraph of the description; also next to a `$ref` |
| `oneOf` with `discriminator` | Sealed class + switch expression dispatch; opt-in `Unknown<Name>` variant for values the client does not know |
| `discriminator.defaultMapping` | A missing or unmapped discriminator value decodes into the default schema, for `oneOf` and `allOf` bases; it takes precedence over the `Unknown<Name>` variant |
| `oneOf` without `discriminator` | Sealed class + `fromJson` that tries each variant, in descending order of required and then declared property counts, with ties (including overlapping scalars) in spec order |
| `anyOf` | Generated like `oneOf` (without a `discriminator`, variants are tried in descending order of required and then declared property counts, with ties (including overlapping scalars) in spec order); `{type: 'null'}` branches make the result nullable — a property, an array item, a map value or a response body |
| `servers` | `servers[0]` with its variable defaults is the default base URL; every server is listed in `static const List<String> servers`, and a server with `variables` gets a `static String serverN({...})` builder (typed enum for variables with `enum`) |
| `servers` on a path item or an operation | The operation is sent to the first of those servers (variable defaults substituted). An absolute one ignores the client's `baseUrl`; a relative one is resolved against it (RFC 3986), so `/v2` replaces its path |
| `securitySchemes` | `bearer`, `basic`, `apiKey` (header and query), `oauth2` and `openIdConnect` (bearer token from an async provider; no login flows); `mutualTLS` is configured on the HTTP client, see [Authentication](docs/advanced.mdx) |
| `security` (document and operation level) | Supported: each operation's requirements (override, `security: []`, alternatives, optional `{}`, combined schemes) decide which auth interceptors apply |
| Path parameters | Supported; `style` (`simple`, `label`, `matrix`) and `explode` honoured for primitives, arrays and objects, each piece URI-encoded via `Uri.encodeComponent` |
| Query parameters | Supported (required and optional); `style` (`form`, `spaceDelimited`, `pipeDelimited`, `deepObject`) and `explode` honoured, arrays typed from `items`; `allowReserved` keeps RFC 3986 reserved characters unencoded, except `#`, `&` and `+` |
| Header parameters | Supported (required and optional); typed from the schema and serialized with the `simple` style. `Accept`, `Content-Type` and `Authorization` are optional, and a passed value wins |
| Parameters with `content` (path, query, header, cookie) | Typed from the media type's schema; `application/json` is sent JSON-encoded, `text/*` as is, other media types warned about |
| Cookie parameters | Supported (required and optional); sent in one `Cookie` header, `form` style (`explode` honoured), values percent-encoded; not sent on Flutter web |
| Request body (JSON) | `application/json`, `; charset=…` and `*/*+json` resolved to a typed `body` parameter |
| Request body (`application/x-www-form-urlencoded`) | Typed `body` parameter, url-encoded; `style`/`explode` of arrays honoured, unsupported encodings warned about |
| Request body (`multipart/form-data`) | Typed `body` parameter, encoded into an `ApiMultipartBody`; binary properties → `ApiMultipartFile` |
| Request body (other media types) | `Object body` sent as-is with a `contentType` parameter; build warning emitted |
| Response types | The 2xx response bodies, decoded by status: JSON (also a non-binary `*/*` or `application/*`) decoded, `text/*`/XML → `String`, other → `Uint8List` |
| Streamed responses (`text/event-stream`, `application/jsonl`, `application/x-ndjson`, `application/json-seq`, or any with an `itemSchema`, except `multipart/*`) | `Stream<T>`, read as it arrives; server-sent events are `ApiServerSentEvent<T>`. When the response declares several media types, the JSON one, else the first, keeps the method name, and each other stream gets a method named after its media type (`<name>EventStream` for server-sent events, `<name>Jsonl` for JSON Lines) |
| Status code and headers | `<name>WithResponse()` returns `ApiResponse<T>`, decoded by the actual status; declared response headers (also `components/headers`) are typed, `Content-Type` excepted |
| Error responses | Sealed `ApiException`: an exception with a typed `body` for each declared `4xx`, `5xx`, range and `default` response; `ApiDecodingException` when a successful body does not decode; `ApiTransportException` when no response arrives or it cannot be read |
| Tags | One service class per tag; untagged ops → `DefaultApi` |
| OpenAPI 3.2 `query` and `additionalOperations` | Supported — full methods with parameters, request body and typed response; a mixed-case method is sent in upper case (Dio and `dart:io` upper-case it) |
| `webhooks` (3.1+) | Models of the request bodies and responses, named after the webhook; no handlers, services or parameters |
| `callbacks` | Models of the request bodies and responses, named after the callback; no handlers, services or parameters |
| Response `links` | Documented on the generated method: the method to call and the values to pass |

### Keywords that are not enforced

The generator produces types and (de)serialization, not a validator. These JSON Schema keywords are accepted in a spec and not enforced, by design: a field that violates them still decodes, and nothing rejects it on `toJson`. Validate on the server (or with a dedicated validation layer), not in the generated models.

| Keywords | Why they are not enforced |
|----------|---------------------------|
| `minimum`, `maximum`, `exclusiveMinimum`, `exclusiveMaximum`, `multipleOf` | Numeric constraints do not change the Dart type, and enforcing them would make `fromJson` throw on payloads the server already accepted. |
| `minLength`, `maxLength`, `pattern` | Same: they constrain values, not types. |
| `minItems`, `maxItems`, `uniqueItems` | Same. Arrays are plain `List<T>`, not sets. |
| `minProperties`, `maxProperties` | Same. |
| `required` | Only decides nullability (a property that is not required becomes nullable, unless it has a constant `default`). Nothing beyond the Dart type is checked. |
| `if` / `then` / `else`, `dependentRequired`, `dependentSchemas`, `not` | Conditional and negated schemas cannot be expressed as a static Dart type. |
| `unevaluatedProperties`, `unevaluatedItems` | They depend on annotation results across `allOf`/`oneOf`, which a static type cannot represent. |

The validation keywords of a property (`minimum`, `maximum`, `exclusive*`, `multipleOf`, `minLength`, `maxLength`, `pattern`, `minItems`, `maxItems`, `uniqueItems`, `minProperties`, `maxProperties`) declared on the property itself are rendered as a doc comment on the generated field, so they stay visible to whoever reads the model. Keywords declared on a schema the property references through `$ref` are not repeated on the field:

```dart
/// Constraints: minimum 0, maximum 100.
final int? score;
```

**`int64` on Flutter web.** `type: integer` (with or without `format: int64`) is a Dart `int`. On the web `int` is a JavaScript number, so integers outside the safe range (-(2^53 - 1) to 2^53 - 1) may lose precision when decoded. If your API returns such values (snowflake ids, large counters), have the server serialize them as JSON strings and declare them as `type: string` in the spec (changing only the spec makes decoding a JSON number fail), or handle them outside the generated models.

## Caching and rebuilds

There is no bespoke cache layer — the spec is re-parsed synchronously on every `build_runner build` invocation (cheap: pure in-memory YAML/JSON parsing), but build_runner's own incremental engine (asset digests) skips re-formatting and re-writing unchanged output, and `--delete-conflicting-outputs` cleans up stale files. Nothing to configure or delete to force a rebuild — `build_runner build` always reflects the current spec.

## Repository Structure

```
dart_openapi_generator/
├── lib/src/
│   ├── builder/                     ← OpenApiBuilder (build_runner entry)
│   ├── generator_config.dart        ← GeneratorConfig, sourced from build.yaml options
│   ├── date_time_converter.dart     ← DateTimeConverter enum
│   ├── model_class_modifier.dart    ← ModelClassModifier enum
│   ├── unknown_discriminator.dart   ← UnknownDiscriminator enum
│   ├── parser/                      ← OpenAPI 3.x YAML/JSON parser
│   ├── generator/                   ← ModelGenerator, ServiceGenerator, AggregatorGenerator
│   ├── writer/                      ← FileWriter (format + barrel)
│   └── spec_loader.dart             ← readLocalSpec (sync)
├── test/                            ← generator test suite
├── example/                         ← consumer project exercising current features
│   ├── openapi/example_api.yaml
│   ├── build.yaml                   ← builder options
│   └── lib/
│       ├── main.dart                ← usage example
│       └── generated/               ← regenerated by CI
├── docs/                            ← docs.page MDX source
└── pubspec.yaml                     ← the package itself + pub workspace root (example/ is the only member)
```

## Running Tests

```sh
dart test
```

End-to-end validation with the example project:

```sh
cd example
dart pub get
dart run build_runner build --delete-conflicting-outputs
dart analyze lib/generated/
```

## Example

The `example/` directory in the [repository](https://github.com/AngeloAvv/dart_openapi_generator) demonstrates a complete setup:

- `example/openapi/example_api.yaml` — the spec
- `example/build.yaml` — builder options
- `example/lib/main.dart` — usage example
- `example/lib/generated/` — the committed generated output

## Contributing

1. Fork the repository and create a feature branch.
2. Keep `dart analyze` clean and `dart format` idempotent.
3. Add or update tests for any changed behaviour. Run `dart test`.
4. Open a pull request describing what changed and why.

Bug reports and feature requests: [issue tracker](https://github.com/AngeloAvv/dart_openapi_generator/issues).

## License

MIT — see [LICENSE](LICENSE).

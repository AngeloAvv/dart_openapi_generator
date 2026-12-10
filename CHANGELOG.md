# Changelog

All notable changes to `dart_openapi_generator` will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- **The validation keywords of a property are rendered as a doc comment on its generated field.** `minimum`, `maximum`, `exclusiveMinimum`, `exclusiveMaximum`, `multipleOf`, `minLength`, `maxLength`, `pattern`, `minItems`, `maxItems`, `uniqueItems`, `minProperties` and `maxProperties` now produce a line such as `/// Constraints: minimum 0, maximum 100.` above the field. Documentation only: nothing is enforced, and a field whose schema declares none of them generates exactly as before. ([#68](https://github.com/AngeloAvv/dart_openapi_generator/issues/68))
- **`anyOf` support.** A schema using `anyOf` stopped the build with a parse error. It is now generated like a `oneOf`: a sealed class whose `fromJson` dispatches on the `discriminator` when one is declared, and otherwise tries the variants most specific first and returns the first that decodes. `{type: 'null'}` branches make the result nullable instead of becoming a variant, as do `nullable: true` on the `anyOf` and a branch that accepts `null` itself (`type: [string, 'null']`), so the OpenAPI 3.1 idiom `anyOf: [{$ref: Foo}, {type: 'null'}]` that Pydantic and FastAPI emit for `Foo | None` is a nullable `Foo`, and `anyOf: [{type: string}, {type: 'null'}]` is a `String?`. This holds wherever the schema appears: a property, an array item (`List<Foo?>`), a map value (`Map<String, Foo?>`) or a response body (`Future<Foo?>`, which returns `null` for a `null` body instead of throwing, whether the body is a component or inline). A named component `Foo: {anyOf: [{$ref: Bar}, {type: 'null'}]}` is generated exactly like its OpenAPI 3.0 spelling `{allOf: [{$ref: Bar}], nullable: true}`.
- **`int | float` is a `num`.** A union of `integer` and `number` (`anyOf` or `oneOf` of the two, or `type: [integer, number]`), which Pydantic and FastAPI emit for `int | float`, is generated as Dart's `num` rather than a sealed class, so `1` stays an `int`, `1.5` a `double`, and both round-trip unchanged. With a `null` branch it is a `num?`; a named component is a `typedef` of `num`. Before, `type: [integer, number]` was generated as an `int`, and `type: [integer, number, 'null']` as a `Map<String, dynamic>`.
- **Nullable array items and map values.** An array item or `additionalProperties` value marked nullable (`nullable: true`, `type: [T, 'null']`, or a nullable `anyOf`) is typed `T?` and decoded as `null` instead of failing on the first `null` element.

### Changed (breaking)

- **Auth interceptors only add credentials to the operations that require them.** `security` was parsed and then ignored: `bearerAuth`, `basicAuth`, `apiKeyAuth` and `apiKeyQueryAuth` added the credentials to every request, so an operation with `security: []` (a login, a sign-up) still received the `Authorization` header or API key, and an operation that required another scheme got the wrong credentials, which also leaks them when a path is served by another host. Each operation now writes its security requirements (its own `security`, or the document-level one when it declares none) to `Options.extra['security']`, as a list of alternatives mapping a scheme name to its scopes, and the interceptors add their credentials only when the scheme is named there. `security: []` sends nothing (it writes an empty list, which also replaces a `security` entry set in the `BaseOptions` of your `Dio`); alternatives (`[{a: []}, {b: []}]`), optional security (`[{}, {a: []}]`) and combined schemes (`{a: [], b: []}`) send the credentials of every scheme they name for the interceptors you installed. The `extra` you pass to a method is merged over the generated one. Each factory gains a named `scheme` parameter (the name of the scheme it serves, defaulting to the first one of its kind in the spec) for specs with several schemes of the same kind. **Breaking for existing code:** a request that names no scheme in its `security` (an operation with no `security` in a spec that has none at the document level, or one sent through the same `Dio` outside the generated services) no longer gets credentials from these interceptors. ([#49](https://github.com/AngeloAvv/dart_openapi_generator/issues/49))

### Documentation

- **The JSON Schema keywords the generator does not enforce are documented.** The README and `docs/advanced.mdx` now list the validation keywords (`minimum`, `maximum`, `exclusive*`, `multipleOf`, `minLength`, `maxLength`, `pattern`, `minItems`, `maxItems`, `uniqueItems`, `minProperties`, `maxProperties`, `required` beyond nullability), the conditional and dependent keywords (`if`/`then`/`else`, `dependentRequired`, `dependentSchemas`, `not`) and `unevaluatedProperties`/`unevaluatedItems` as unsupported by design, with the reason, and warn that `int64` values above 2^53 lose precision on Flutter web. ([#68](https://github.com/AngeloAvv/dart_openapi_generator/issues/68))

### Fixed

- **Primitive request and response bodies are sent and decoded as primitives.** A JSON body whose schema is a primitive (inline, or a component generated as a `typedef`) was typed as `Map<String, dynamic>` or as the typedef's name and handled as a class: a response was decoded with `Score.fromJson(data)` or as a map, a request was sent with `body.toJson()`, and a list response of inline primitives or inline objects was decoded with `Map<String, dynamic>.fromJson`, none of which compiles or works. A primitive body is now its Dart type (`Future<num>`, `Future<String?>`, `Future<List<String?>>`), decoded with a cast; a list of inline objects is a `List<Map<String, dynamic>>`. A request body that is a primitive or a list of primitives (`String`, `bool`, `List<String?>`, ...) is JSON-encoded before it is handed to Dio, which would otherwise send a string unquoted, and a number, a boolean or a list of strings through `toString()` and without a JSON `Content-Type`; a required nullable one (`anyOf: [{type: integer}, {type: 'null'}]`) is an `int?` and sends a JSON `null`. A response that can only be `null` (`{type: 'null'}`) is a `Future<void>` instead of a map or a class that is never generated. A property, list item or map value whose schema is an `allOf` around a primitive component, or an alias of such an alias, is likewise decoded and encoded as the primitive, not with `fromJson`/`toJson()`.
- **A property whose schema is a named union with a non-object branch is decoded.** A property referencing a `oneOf` (or `anyOf`) with a primitive or array branch was decoded with `Union.fromJson(json['x'] as Map<String, dynamic>)`, which threw a `TypeError` for every payload of those branches. It now passes the value uncast, as list items and response bodies already did, also through an `allOf` around it or a nullable `$ref` to it.
- **`$ref` to `components/requestBodies`, `components/responses` and path items is followed.** A request body or a response declared as a Reference Object was read as an empty object: the method had no `body` parameter and returned `Future<void>`, and a `$ref` path item (`components/pathItems` in 3.1, or any local pointer) dropped every operation under it. All three now resolve like the parameter `$ref` already did, chains of references included, and a circular chain fails the build with the pointer of the offending reference. A path item `$ref` next to local fields keeps them: the referenced item is the base, the local fields it does not define are added, and a local field wins over the referenced one on conflict. Local pointers may traverse array indices (`#/x-path-items/0`). ([#34](https://github.com/AngeloAvv/dart_openapi_generator/issues/34))
- **`allOf` inheritance no longer drops inherited properties.** An `allOf` member that was itself an `allOf` (the default output of Spring, NestJS and .NET for class hierarchies: `Dog` extends `Pet` extends `Entity`) was skipped, so `Dog` only had its own properties and silently lost `id` and `name` on decode and encode. Members are now flattened recursively, merging every ancestor's properties and `required` names (when two members declare the same property, the first declaration wins). On a component schema, the `properties`, `required` and typed `additionalProperties` declared beside an `allOf` are merged as one more member when a direct member is an object or an `allOf` (siblings of a direct enum or primitive member are still ignored, and so are the siblings of inline `allOf` wrappers). A member that cannot be merged into an object (a `oneOf`, an array or a primitive) is reported as a build warning on the generated model instead of being dropped silently (inline `allOf` property schemas are not checked); an `anyOf` member is reported the same way, and a lone `$ref` to a named enum or primitive keeps its previous output. A member's typed `additionalProperties` is kept with the generator's existing object handling (extras under a nested `additionalProperties` JSON key; the first typed declaration wins). Form and multipart bodies declared with such a schema use the merged properties (a multipart body does not send an inherited `additionalProperties` map). Date-time values of a typed `additionalProperties` map are now encoded in `toJson`.
  - **Breaking:** inherited required properties become required constructor parameters, so `Dog(...)` calls that omit `id` or `name` stop compiling. A component that wraps a single object `$ref` and declares non-empty `properties` or `required`, or a typed `additionalProperties`, beside its `allOf` gets its own class instead of aliasing the referenced one, so properties that reference it change type. A model that gains an `additionalProperties` map from a member gains that constructor parameter.
  - **Other output changes**, including specs without nested `allOf`: when a declared property already resolves to the Dart name `additionalProperties`, the synthetic map takes the first free numbered name (`additionalProperties2`, …) instead of clashing (a property literally named `additionalProperties` shares the JSON key, so no map is generated); and `toJson` of any object whose `additionalProperties` map holds date-time values now encodes them. ([#32](https://github.com/AngeloAvv/dart_openapi_generator/issues/32))
- **Query parameters are serialized according to their `style` and `explode`.** They were handed to Dio as-is, so an array always went out exploded (`ids=1&ids=2`) and an object in bracket notation (`filter[name]=x`), whatever the spec said. Now `form` with `explode: false` gives `ids=1,2` and `filter=name,x,min,1`, a `form` object is exploded into top-level keys (`name=x&min=1`), `spaceDelimited` and `pipeDelimited` join with an encoded space and a pipe, and `deepObject` keeps the brackets. Properties that are `null` are not sent, and enum and `date-time` items are sent as their wire value. A style that cannot express the parameter (`pipeDelimited` on an object, or `simple`, `label` and `matrix`, which do not exist for query parameters) warns and falls back to `form`. A union of primitives is sent as its value, and `items: {nullable: true}` gives a `List<int?>`. ([#44](https://github.com/AngeloAvv/dart_openapi_generator/issues/44))
- **`readOnly` and `writeOnly` properties are honoured.** Both keywords were ignored, so a `required` server-assigned `id` had to be made up by the caller and was sent back to the server, and a `required` `password` that responses never carry made `fromJson` throw. Both generate a nullable field. A `readOnly` property is optional in the constructor and omitted from `toJson()` (and from `multipart/form-data` bodies); a `writeOnly` one is optional in `fromJson`, still sent by `toJson()`, and stays `required` in the constructor when the spec requires it and its schema is not `nullable` (a `nullable` one is optional). A `required` `readOnly` property is still required by `fromJson`, so a `oneOf` dispatch keeps telling its branches apart. Both flags are read through a `$ref` to a component. A model keeps being one class for requests and responses. **Breaking:** the field of a `readOnly` or `writeOnly` property changes from `T` to `T?`, and a `readOnly` one is no longer `required` in the constructor. Specs without these keywords generate byte-identical output. ([#50](https://github.com/AngeloAvv/dart_openapi_generator/issues/50))
- **Two `oneOf` unions sharing two or more branches generate a `fromJson` that compiles.** A `$ref` branch listed by several unions implements all of them, so with a `discriminator` on one of them the arms of its `switch` (`Cat.fromJson(json)`, `Dog.fromJson(json)`) had no single common supertype: Dart inferred `Object` and the build output failed with `A value of type 'Object' can't be returned from the constructor 'Pet.fromJson'`. The `switch` of such a union is now cast to the union (`} as Pet;`). A union whose branches are not all shared with another union, and every other spec, generates byte-identical output. ([#27](https://github.com/AngeloAvv/dart_openapi_generator/issues/27))

### Breaking

- **A `oneOf` of `integer` and `number` is a `num`.** A named component `Score: {oneOf: [{type: integer}, {type: number}]}` was generated as a sealed class `Score` with the variants `ScoreInt` and `ScoreDouble`; it is now `typedef Score = num`. Replace `Score.fromJson(json)` with the value itself (`json as num`), pass a `num` where a `ScoreInt(1)` or `ScoreDouble(1.5)` was built, and replace a `switch` over the variants with `is int` / `is double` checks, or no check at all. An inline `oneOf` of the two changes from `dynamic` to `num`, and `type: [integer, number]` from `int` to `num`, so a value read into an `int` variable now needs `.toInt()` or an `as int` cast. `anyOf` unions are new in this release, so they need no migration.
- **Array query parameters are typed from `items`.** `List<dynamic>? ids` is now `List<int>? ids`, and an object query parameter without `style: deepObject` is sent as top-level keys (`name=x`) instead of `filter[name]=x`. Adjust call sites passing a `List<dynamic>`, and servers relying on the bracket notation need `style: deepObject` in the spec.

## [0.7.0] - 2026-12-07

### Added

- **A `oneOf` with a `discriminator` can decode a value it does not know instead of throwing.** `fromJson` raised `ArgumentError('Unknown X discriminator value: ...')` for a discriminator value outside `discriminator.mapping`, so a client released before the backend added a variant failed to decode the whole payload around it, and, now that lists and maps of unions are decoded element by element, a single unknown element failed the whole parent. Two new `build.yaml` options opt in: `unknown_discriminator` (`strict`, the default, or `lenient` for every `oneOf` with a discriminator) and `lenient_unions` (a list of schema names, to make only those unions lenient, even with `strict`). A lenient union gets an `Unknown<Name>` variant (`UnknownMarket` for `Market`) holding the raw payload in `json`, which `fromJson` returns for an unrecognised value and `toJson` hands back untouched. Its `==` and `hashCode` compare the payload deeply. A missing or `null` discriminator is still an `ArgumentError`: the fallback covers new variants, not malformed payloads. The name takes a counter when a component already has it (`UnknownMarket2`). A name in `lenient_unions` that is not a `oneOf` with a discriminator, or an invalid `unknown_discriminator`, fails the build with a message naming it. Nothing changes in the spec, and the default `strict` output is byte-identical.

### Fixed

- **Lists and maps of `oneOf`/`allOf` schemas are decoded element by element.** An array whose items are a named `oneOf` or `allOf` (and an `additionalProperties` map whose values are one) emitted its items as-is, so a `List<Shape>` was decoded with `(json['shapes'] as List<dynamic>).cast<Shape>()`. That compiles and even survives `fromJson`, because `cast` is lazy, then throws `_Map<String, dynamic> is not a subtype of Shape` on the first element access. Items are now decoded with `Shape.fromJson(e as Map<String, dynamic>)`, also inside nested lists. A union with a non-object branch takes its item uncast, since its `fromJson` accepts `Object?`, and an `allOf` wrapping a single enum casts to the enum's primitive type (through `num` for a `number` enum, since `jsonDecode` yields an `int` for `1`), as single fields already did. An `allOf` wrapping a single primitive component (a `typedef`, with no `fromJson`) is decoded as the primitive. Specs without such lists or maps generate byte-identical output.

## [0.6.0] - 2026-11-08

### Changed (breaking)

- **Inline `enum` properties are no longer generated as `dynamic`.** A property declared as `type: string` + `enum` directly on an object (rather than as a `$ref` to a component enum) lost its type: the field was `dynamic`, `fromJson` cast to `dynamic` and optional ones became `dynamic?`, which the analyzer flags as `unnecessary_question_mark`. Each inline enum now gets an enum class named after the owner and the property (`Ticket.status` → `TicketStatus`), generated exactly like a component enum, with typed `fromJson`/`toJson`. This covers component schemas, `allOf` members, the inline request and response bodies of an operation (`CreateTicketRequestSeverity`) and arrays of inline enums (`List<TicketLabels>`). When the name is already taken by a component, a counter is appended (`TicketKind2`). An inline enum with no property to name it after (an inline enum parameter, an `additionalProperties` value) is typed with its wire type (`String`, `int` or `double`) instead of `Map<String, dynamic>` or `dynamic`. **Breaking for existing code:** the type of these fields changes from `dynamic` to the generated enum, so code that assigned or compared raw values must use the enum values instead. ([#22](https://github.com/AngeloAvv/dart_openapi_generator/issues/22))

### Changed

- **`dio` constraint raised from `^5.9.2` to `^5.11.1`.** Consumers resolving `dio` below 5.11.1 must upgrade.

### Fixed

- **Parameters declared as `$ref` to `#/components/parameters/*` no longer fail to parse.** Every entry of `parameters` was read as an inline Parameter Object, so a Reference Object such as `{ $ref: '#/components/parameters/TenantId' }` stopped the build with `Parameter at index 0 is missing required "name" field.` Operation-level and path-level references are now resolved, and the generated code is identical to the one produced with the component inlined. A reference to a component that does not exist, an external reference and a circular chain of references are reported as parse errors pointing at the reference.
- **Multi-line descriptions no longer break the generated services.** A parameter `description` with a line break was written with the `///` prefix on its first line only, so the rest landed in the file as bare text and `dart_style` aborted the build with "Expected to find ';'". Parameter descriptions now share one helper with operation descriptions: every line is a doc line, blank lines become `///`, and `\r\n` line endings are handled. An operation `summary` with a line break is split the same way. ([#19](https://github.com/AngeloAvv/dart_openapi_generator/issues/19))

## [0.5.0] - 2026-10-21

### Added

- **`application/x-www-form-urlencoded` and `multipart/form-data` request bodies.** The operation parser only read `content['application/json']`, so a body declared only as a form was dropped without a warning: the generated method had no `body` parameter at all, and the only workarounds were to declare the same schema under `application/json` and force the `Content-Type` through `headers`, or to call Dio by hand. Form bodies are now typed with their model like JSON ones.
  - **url-encoded**: sent as `body.toJson()` with `Options(contentType: Headers.formUrlEncodedContentType)`. Null fields are omitted, booleans are `true`/`false`, dates and enums use their `toJson()` value, objects use bracket notation (`deepObject`). Arrays honour the Encoding Object: the default `style: form` + `explode: true` repeats the field, `explode: false` and the `spaceDelimited`/`pipeDelimited` styles become a Dio `ListParam` (`csv`/`ssv`/`pipes`).
  - **multipart**: a new `FormData` is built inside the method on every call, one part per property. Properties with `format: binary` (3.0) or a `contentMediaType` without `contentEncoding` (3.1), alone or in an array, are `MultipartFile` fields on the model and are sent as a `clone()`, so the caller's file is never used up and the same body can be sent twice. Objects are `application/json` parts, and `encoding.contentType` is honoured: from a comma-separated list the first concrete media type is used, and a range such as `text/*` falls back to the part's default type, both with a warning, since a part is sent with one concrete type. The dartdoc of every multipart method states that a `FormData` can be sent only once, so an interceptor that sends the request again (a token refresh, a retry) has to send `(options.data as FormData).clone()`.
- **Untyped request bodies.** A body whose media type is neither JSON nor a form (`application/octet-stream`, `text/plain`, `image/*`, ...) is now an `Object body` sent as it is, with a `String contentType` parameter defaulting to the spec's media type — required when the spec only gives a range such as `image/*`. It used to be dropped.
- **Non-JSON responses.** A `text/*` or XML primary response is returned as a `String` (`ResponseType.plain`), any other non-JSON one as a `Uint8List` (`ResponseType.bytes`). They used to return `Future<void>`, discarding the body.
- **JSON media type variants.** `application/json; charset=utf-8` and every `*/*+json` (`application/problem+json`, `application/vnd.api+json`, `application/merge-patch+json`) are JSON: their bodies are typed and their responses decoded. A request media type other than plain `application/json` is set as `contentType`.

### Changed

- **When a body or a response declares several media types**, the generated method uses the first JSON one, then `application/x-www-form-urlencoded`, then `multipart/form-data`, otherwise the first declared. Specs that declare a form body *and* its JSON twin keep generating the JSON call, unchanged; drop the JSON twin to get the form call.
- **Nothing is dropped silently any more.** Every body or response the generator cannot type, and every Encoding Object it cannot honour (an object property not in `deepObject` style, an array of objects, `allowReserved`, a part `contentType` in a url-encoded body, per-part `headers`), is a build warning naming the operation and the media type. A JSON body or response declared without a schema is warned about too, and so is a model with files sent as a multipart body that is also used outside multipart bodies, where its `MultipartFile` fields cannot be encoded to or decoded from JSON.
- **Generated code changes only where the spec has non-JSON bodies or responses.** For specs using `application/json` only, the output is byte-identical. A method whose non-JSON response used to return `Future<void>` now returns `Future<String>` or `Future<Uint8List>` — source-compatible for callers that only `await` it.

## [0.4.0] - 2026-09-28

### Added

- **`model_class_modifier` option: generated models can now be mocked.** Models were emitted as `final class`, and `final` forbids `implements` outside the declaring library — which is exactly the relation a test double needs, since `mockito` generates `class MockUser extends Mock implements User` and its `SmartFake` fallback implements the type too. The symptom was a `MissingDummyValueError` naming `mockito` rather than the model, thrown while the stub was being *defined* (`when(...)`) rather than when the stubbed method was called, and it spread to every layer whose contract carried a generated model. Setting `model_class_modifier: "none"` in `build.yaml` emits models as plain `class` declarations instead. Applies to object classes (including `allOf`) and `oneOf` variant arms. **The default is unchanged (`"final"`), so existing output is byte-identical.** See [Testing](https://docs.page/angeloavv/dart_openapi_generator/advanced#testing).

  Two kinds of generated type are deliberately out of reach of this option and still need `provideDummy`: `oneOf` wrappers, which are `sealed` because that is what makes `switch` over the union exhaustive, and generated enums, which can never be implemented.

## [0.3.0] - 2026-08-18

### Fixed

- **`oneOf` branches that are `$ref`s to component schemas are no longer stolen from the rest of the spec.** A `oneOf` variant was assumed to be a type dedicated to that one union, so every variant was emitted *inside* the wrapper's file and skipped in the standalone-file loop. For a `$ref` branch that assumption is wrong: `#/components/schemas/Customer` is a shared component, and other schemas reference it. The result was that `models/customer.dart` was never written while every model with a `$ref: Customer` property still imported it (`uri_does_not_exist`, `undefined_class`), and that a component used by two unions — the request and the response of one endpoint, typically — was emitted twice with two different supertypes (`ambiguous_export` on the barrel). A component is now emitted exactly once and reused: the reproduction from the bug report goes from 5 analysis errors to none.
- **Anonymous `oneOf` branches no longer crash the generator.** An inline (non-`$ref`) variant was looked up in the name registry under a synthesised name that was never registered, throwing `StateError`. Those names are registered now, which also gives them the usual duplicate-name detection.
- **Top-level `typedef Name = List<Item>;` schemas now import their item type.** The alias was emitted without the import it needs.
- **Path parameters that are not strings no longer break compilation.** `Uri.encodeComponent` takes a `String`, but the generated service passed the parameter as-is for everything except enums, so `{ "type": "integer" }` on a path parameter emitted `Uri.encodeComponent(id)` and failed with `argument_type_not_assignable`. The Dart type was always correct — only the URL serialization was missing. The only workaround was to declare the parameter as a string in the spec. Non-string parameters are now converted (`id.toString()`), and generated types serialize through `toJson()` first so their wire value is used. String parameters are emitted exactly as before. An array path parameter converts as well but warns, since OpenAPI `style`/`explode` are not implemented.
- **Synthesised `oneOf` variant class names no longer collide with a real component schema.** The class generated for a non-object branch is named `<Wrapper><TypeSuffix>` (e.g. `FooString`); a spec that also declares a component with that exact name produced two classes with the same name in two files — `ambiguous_export` on the barrel, the very failure this release fixes. The synthesised name now yields and is disambiguated automatically (`FooString2`), so the user's component always keeps its name.
- **A `oneOf` branch whose `$ref` cannot be resolved to a component schema no longer crashes the build.** It used to reach the name registry unregistered and throw a raw `StateError` with an internal message. The branch is now skipped with a warning naming the unresolved target, and the rest of the union is still generated.
- **A list response whose items are a polymorphic `oneOf` no longer throws at runtime.** Each item was decoded with `Wrapper.fromJson(e as Map<String, dynamic>)`; an element matching the union's non-object branch — the only reason that branch exists — failed the cast. The cast is gone; the generated `fromJson` already accepts `Object?`.

### Changed (breaking)

- **A `oneOf` wrapper and its `$ref` branches are emitted into the same file, and the branches `implements` the wrapper instead of extending it.** Dart only allows a `sealed` type to be implemented from within its own library, and a `sealed` wrapper is what makes `switch` exhaustiveness work. Keeping both properties — reusable standalone branches *and* an exhaustive union — requires them to share a library. Two unions that share a branch are therefore emitted together. Consequences for existing code: pattern matching (`case Circle c:`) is unaffected, but a class that used to `extend` its wrapper now implements it, and models move between files. **Class names never change**, so import the generated barrel (`generated.dart`) rather than individual model files; the internal file layout is a function of the spec's `oneOf` graph and is not part of the public contract.
- **`oneOf` without a `discriminator` now decodes instead of throwing.** `fromJson` used to throw `UnimplementedError` unconditionally, which made those endpoints undecodable. It now tries the variants and returns the first that decodes, ordered most-specific-first — by number of required properties, then declared properties, then spec order. That order matters: `Customer{id}` is a subset of `Driver{id, license}`, and trying the narrow variant first would swallow every payload of the wide one. Two variants that accept the same payload remain genuinely ambiguous — add a `discriminator.propertyName` to decide explicitly.
- **Path and query parameters with `format: date-time` are now typed `DateTime`, not `String`.** The models already mapped that format to `DateTime`, so the same schema had two different Dart types depending on where it appeared. Parameters are now serialized with `toIso8601String()` before URL encoding. Known limitation: the `date_time_converter: timestamp` option is not yet honoured on parameters — it applies to model properties only.

### Changed

- **The non-200 primary-response warning is aggregated.** One warning per operation ("using 201 as primary response") produced dozens of lines on a large spec, for behaviour that is correct and needs no attention. A single line now reports the count and the operations concerned.
- **Object-typed path parameters warn.** They were interpolated as `toJson().toString()`, writing a Dart map literal into the URL; OpenAPI `style`/`explode` serialization is not implemented, so the case is now flagged like the array one.
- **A discriminator `mapping` pointing at an unregistered schema raises a readable `OpenApiParseException`** instead of a raw `StateError`.
- **Generated unions without a discriminator carry their own dartdoc**, stating the order in which variants are tried, that a variant's parse errors are swallowed, and that `discriminator.propertyName` is the way to decide explicitly. Previously that contract lived only in this changelog.
- **A collapsed single-branch `oneOf` keeps the wrapper's `description`** when the branch is inline and declares none of its own.

### Added

- **`oneOf` branches that are not objects are supported.** Array, primitive and enum branches used to be dropped with a warning, leaving the union without a case for them. They are now emitted as a generated class holding the decoded `value` (e.g. `final class GetPointsResponsePointList extends GetPointsResponse { final List<Point> value; }`). A union with such a branch cannot promise a JSON object, so its `toJson`/`fromJson` widen to `Object?` and the service call site stops typing the Dio response — unions of objects keep the narrower `Map<String, dynamic>` signature and are unchanged.
- **A single-branch `oneOf` written inline is collapsed to its branch.** `{ oneOf: [ { type: string } ] }` on a path parameter is a `String`; it no longer produces a `sealed` wrapper with one case. A *named* single-branch `oneOf` is left alone — collapsing it would make the component disappear.

## [0.2.0] - 2026-07-19

### Added

- The barrel file is now named after `output_dir`'s last path segment instead of a hardcoded
  `generated.dart` — e.g. `output_dir: "lib/services/network/petstore_client"` produces
  `petstore_client.dart`. Keeps multiple generated clients in the same app collision-free.

### Changed

- Repository flattened: `packages/dart_openapi_generator/` no longer exists — the package now
  lives at the repo root (`lib/`, `test/`, `build.yaml`, `pubspec.yaml`). The repo root is both
  the published package and the pub workspace root, with `example/` as its only member.

### Fixed

- **Single-pass `build_runner build`.** The builder used to write generated files via raw
  `dart:io`, invisible to build_runner's asset graph — a downstream builder (e.g. a consumer's
  own `source_gen`-based builder importing a generated type) could never resolve them on the
  first build, only on a second, identical run. The builder factory now computes the spec's
  exact output file list *synchronously*, before build_runner freezes its asset graph, and
  `build()` writes via `buildStep.writeAsString` against those declared paths — so generated
  files are tracked like any other asset and resolve correctly in a single pass.

### Changed (breaking)

- **`dart_openapi_generator_annotations` is removed.** There is no more `@OpenApiGenerator`
  Dart annotation — configuration (`input_spec`, `output_dir`, `client_name`,
  `date_time_converter`, `debug_logging`) now lives in the `options:` block of your project's
  `build.yaml`. This is a direct consequence of the single-pass fix: config must be readable
  synchronously in the builder factory, before any Dart element resolution is possible.
- **`RemoteSpec` (HTTPS spec URLs) is removed.** Only local spec files are supported — the
  builder factory reads the spec synchronously, and there is no synchronous HTTP client in Dart.
- **The bespoke spec-unchanged cache (`CacheManager`, `skipIfSpecIsUnchanged`, `cachePath`) is
  removed.** build_runner's own incremental build engine (asset digests) now does this job for
  free, correctly, once output is tracked in its asset graph — the manual MD5/manifest cache
  only existed to work around the old dart:io write.
- **Manual `cleanOutput`/manifest-based deletion is removed.** Stale-output cleanup is handled
  by build_runner's own tracked-asset lifecycle and `--delete-conflicting-outputs`.
- `dart_openapi_generator` no longer depends on `analyzer`, `source_gen`, `http`, or `crypto` —
  none of those are needed once annotation discovery and the HTTP-based `RemoteSpec` loader are
  gone. This removes the package's only major-version-churn-prone dependency (`analyzer`).

## [0.1.1] - 2026-06-09

### Fixed

- `hashCode` generation: use `Object.hashAll` when a model has more than 20 fields — `Object.hash` accepts at most 20 positional arguments
- `_isGeneratedType`: anonymous inline schemas (`name == null`) no longer treated as generated types, preventing spurious import references in generated code
- Enum path parameters: serialize via `.toJson().toString()` before `Uri.encodeComponent` to emit the correct wire value
- Parser: empty `schema: {}` in request body or response content now yields `null` instead of a broken anonymous schema, so the generator correctly emits `Future<void>`

## [0.1.0] - 2026-05-05

### Added

- Initial release — package scaffold (full generator implementation added in v0.1.0 final).

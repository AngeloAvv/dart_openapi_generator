/// Dart reserved words and built-in identifiers that require escaping in
/// generated code.
///
/// Identifiers colliding with any entry in this set are escaped by appending
/// a trailing underscore (e.g. `class` → `class_`, `default` → `default_`).
///
/// Covers Categories 1–3 from the Dart language specification:
///   - Category 1: Reserved words (compiler ERROR if used as identifier)
///   - Category 2: Built-in identifiers (contextual issues)
///   - Category 3: Contextual keywords (async/sync contexts)
///
/// Excludes Category 4 (core type names like `String`, `int`) which are valid
/// as user-defined type names in most contexts.
const Set<String> kDartKeywords = {
  // Category 1 — Reserved words (MUST escape)
  'assert', 'break', 'case', 'catch', 'class', 'const', 'continue',
  'default', 'do', 'else', 'enum', 'extends', 'false', 'final',
  'finally', 'for', 'if', 'in', 'is', 'new', 'null', 'rethrow',
  'return', 'super', 'switch', 'this', 'throw', 'true', 'try',
  'var', 'void', 'while', 'with',
  // Category 2 — Built-in identifiers (SHOULD escape)
  'abstract', 'as', 'base', 'covariant', 'deferred', 'dynamic', 'export',
  'extension', 'external', 'factory', 'Function', 'get', 'hide',
  'implements', 'import', 'interface', 'late', 'library', 'mixin',
  'on', 'operator', 'part', 'required', 'sealed', 'set', 'show',
  'static', 'typedef',
  // Category 3 — Contextual keywords (async context issues)
  'async', 'await', 'sync', 'yield',
  // Dart 3.0 pattern-matching guard keyword
  'when',
};

/// Escapes [identifier] if it collides with a Dart reserved word or keyword.
///
/// Appends a trailing underscore: `class` → `class_`, `default` → `default_`.
/// Returns [identifier] unchanged if it is not in [kDartKeywords].
String escapeKeyword(String identifier) =>
    kDartKeywords.contains(identifier) ? '${identifier}_' : identifier;

/// Members every generated model class has (or that `Object` has), which a
/// property of the same name would clash with.
const Set<String> kReservedMembers = {
  'hashCode',
  'toJson',
  'copyWith',
  'fromJson',
  'runtimeType',
  'toString',
  'noSuchMethod',
};

/// Escapes [identifier] if it is a Dart keyword or one of [kReservedMembers]
/// (`hashCode` → `hashCode_`).
String escapeMember(String identifier) =>
    kReservedMembers.contains(identifier)
        ? '${identifier}_'
        : escapeKeyword(identifier);

/// The types of the runtime files (see `runtimeFiles`), exported from the barrel
/// with everything else.
const Set<String> kRuntimeClassNames = {
  'ApiResponse',
  'ApiResponseWithHeaders',
  'ApiException',
  'ApiResponseException',
  'ApiTransportException',
  'ApiDecodingException',
  'ApiTransportErrorKind',
  'ApiServerSentEvent',
  'ApiTransport',
  'ApiRequest',
  'ApiRawResponse',
  'ApiResponseType',
  'ApiValidateStatus',
  'ApiProgressCallback',
  'ApiListFormat',
  'ApiListParam',
  'ApiBody',
  'ApiJsonBody',
  'ApiFormBody',
  'ApiMultipartBody',
  'ApiRawBody',
  'ApiMultipartFile',
  'ApiCancelToken',
  'ApiHandler',
  'ApiInterceptor',
  'DioTransport',
  'HttpTransport',
};

/// Names the generated code refers to without a prefix and that a schema
/// class must therefore not take: the Dart core types it spells out. The
/// exports of the HTTP client are not among them: no generated service or model
/// imports it.
const Set<String> kReservedClassNames = {
  ...kRuntimeClassNames,
  // dart:core, dart:typed_data and dart:convert, as used by the generated code
  'ArgumentError', 'BigInt', 'Comparable', 'DateTime', 'Deprecated',
  'Duration',
  'Enum',
  'Error',
  'Exception',
  'FormatException',
  'Future',
  'Iterable',
  'List',
  'Map',
  'MapEntry', 'Never', 'Null', 'Object', 'RegExp', 'Set', 'StateError',
  'Stream', 'String', 'StringBuffer', 'Type', 'TypeError', 'Uint8List', 'Uri',
  'bool', 'double', 'dynamic', 'int', 'num', 'void',
  // The same and dart:async, as used by the functions reading streams.
  'BytesBuilder', 'EventSink', 'LineSplitter', 'StackTrace',
  'StreamController', 'StreamTransformer', 'Utf8Decoder',
};

/// Members an enum has (or that `Object` has) and that the generated enum
/// declares itself: a value of the same name would clash with them.
///
/// `copyWith` is not among them: unlike a model class, an enum has none.
const Set<String> kReservedEnumValues = {
  'values',
  'index',
  'hashCode',
  'runtimeType',
  'toString',
  'noSuchMethod',
  'fromJson',
  'toJson',
};

/// Escapes [identifier] if it is a Dart keyword or one of
/// [kReservedEnumValues] (`values` → `values_`).
String escapeEnumValue(String identifier) =>
    kReservedEnumValues.contains(identifier)
        ? '${identifier}_'
        : escapeKeyword(identifier);

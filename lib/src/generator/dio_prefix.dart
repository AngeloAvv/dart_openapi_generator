import 'package:code_builder/code_builder.dart';

/// The URI of the package every service (and a model with files) imports.
const String kDioImport = 'package:dio/dio.dart';

/// The prefix `package:dio` is imported with in every generated file.
///
/// Prefixing keeps the exports of Dio (`Response`, `Options`, `FormData`, ...)
/// out of the library's namespace, so a schema can take any of those names.
/// The trailing underscore makes the prefix unreachable from a spec: a
/// converted identifier never ends with one, except for a keyword or a
/// reserved member, which `dio` is neither of. A plain `dio` would be
/// shadowed by a property, a parameter or the client's own `dio` argument.
const String kDioPrefix = 'dio_';

/// The prefix `package:dio` is imported with in the library of a client named
/// [clientName]: [kDioPrefix], unless the client itself is called that (an
/// import prefix must not share the name of a declaration of its library).
String dioPrefixFor(String clientName) =>
    clientName == kDioPrefix ? '${kDioPrefix}_' : kDioPrefix;

/// The import directive of `package:dio`, with [prefix].
Directive dioImportDirective([String prefix = kDioPrefix]) =>
    Directive.import(kDioImport, as: prefix);

/// [name] — an export of `package:dio` — as the generated code spells it.
String dioRef(String name, [String prefix = kDioPrefix]) => '$prefix.$name';

/// Resolves every `{dio.Name}` of [template] with [dioRef], so a code
/// template that is a raw string needs no interpolation.
String dioTemplate(String template, [String prefix = kDioPrefix]) => template
    .replaceAllMapped(RegExp(r'\{dio\.(\w+)\}'), (m) => dioRef(m[1]!, prefix));

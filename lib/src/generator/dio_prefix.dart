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

/// The import directive of `package:dio`, with [kDioPrefix].
Directive dioImportDirective() => Directive.import(kDioImport, as: kDioPrefix);

/// [name] — an export of `package:dio` — as the generated code spells it.
String dioRef(String name) => '$kDioPrefix.$name';

/// Resolves every `{dio.Name}` of [template] with [dioRef], so a code
/// template that is a raw string needs no interpolation.
String dioTemplate(String template) =>
    template.replaceAllMapped(RegExp(r'\{dio\.(\w+)\}'), (m) => dioRef(m[1]!));

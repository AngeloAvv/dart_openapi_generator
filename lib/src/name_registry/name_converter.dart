import 'keyword_escaper.dart';

/// Anything that cannot be part of a Dart identifier (ASCII letters and digits
/// are kept; `_`, `-`, whitespace, `@`, `.`, `$`, `/`, `:` and non-ASCII
/// characters all separate words).
final _wordSeparators = RegExp(r'[^A-Za-z0-9]+');

/// Converts a spec identifier (snake_case, kebab-case, space-separated, or
/// with any other non-identifier character such as `.` or `@`) to a Dart
/// PascalCase class name.
///
/// The result may be empty or start with a digit; use [toClassIdentifier]
/// for a name that is a valid Dart identifier.
///
/// Examples:
///   `'my_pet_store'`   → `'MyPetStore'`
///   `'payment-method'` → `'PaymentMethod'`
///   `'user profile'`   → `'UserProfile'`
///   `'com.example.Thing'` → `'ComExampleThing'`
///   `'User'`           → `'User'` (already Pascal)
///   `'SCREAMING_SNAKE'`→ `'ScreamingSnake'`
///   `''`               → `''` (empty string preserved)
String toPascalCase(String specName) {
  if (specName.isEmpty) return specName;
  return specName
      .split(_wordSeparators)
      .where((s) => s.isNotEmpty)
      .expand(_splitCamelBoundaries)
      .where((s) => s.isNotEmpty)
      .map((s) => s[0].toUpperCase() + s.substring(1).toLowerCase())
      .join();
}

/// Splits a camelCase or PascalCase segment at lowercase→UPPERCASE transitions.
///
/// Examples:
///   `'createPet'` → `['create', 'Pet']`
///   `'UserRequest'` → `['User', 'Request']`
///   `'SCREAMING'` → `['SCREAMING']` (all-caps: no split)
///   `'user'` → `['user']`
List<String> _splitCamelBoundaries(String s) =>
    s.split(RegExp(r'(?<=[a-z])(?=[A-Z])'));

/// Converts a spec identifier (snake_case, kebab-case, or space-separated)
/// to a Dart lowerCamelCase field name.
///
/// Examples:
///   `'created_at'`    → `'createdAt'`
///   `'user-id'`       → `'userId'`
///   `'FirstName'`     → `'firstname'` (normalizes via PascalCase intermediate)
///   `''`              → `''` (empty string preserved)
String toLowerCamelCase(String specName) {
  final pascal = toPascalCase(specName);
  if (pascal.isEmpty) return specName;
  return pascal[0].toLowerCase() + pascal.substring(1);
}

/// A valid Dart class name for the spec name [specName]: [toPascalCase],
/// prefixed with `N` when it starts with a digit (`2fa` → `N2fa`), `Schema`
/// when nothing identifier-like is left (`@` → `Schema`), and keyword-escaped.
///
/// Does not make the name unique: that is the job of the name registry.
String toClassIdentifier(String specName) {
  var name = toPascalCase(specName);
  if (name.isEmpty) name = 'Schema';
  if (RegExp(r'^[0-9]').hasMatch(name)) name = 'N$name';
  return escapeKeyword(name);
}

/// A valid Dart member name (field, parameter, method) for [specName]:
/// [toLowerCamelCase], prefixed with `n` when it starts with a digit
/// (`2fa` → `n2fa`), `value` when nothing identifier-like is left, and
/// escaped when it is a Dart keyword or a member every generated class
/// already has (`hashCode`, `toJson`, ...).
///
/// Does not make the name unique: that is the job of the name registry.
String toMemberIdentifier(String specName) {
  var name = toLowerCamelCase(specName);
  if (name.isEmpty || !RegExp(r'[A-Za-z0-9]').hasMatch(name)) name = 'value';
  if (RegExp(r'^[0-9]').hasMatch(name)) name = 'n$name';
  return escapeMember(name);
}

/// Dart class name of the generated service for [tag]: `'pet store'` →
/// `'PetStoreApi'`.
///
/// Shared by the service and aggregator generators and by [OneOfPlan], which
/// has to keep its own synthesised names clear of these classes: they share
/// the barrel, so a clash would be an `ambiguous_export`.
String tagToServiceClassName(String tag) => '${toPascalCase(tag)}Api';

/// Converts a Dart PascalCase class name to snake_case for use as a filename
/// fragment.
///
/// Handles consecutive-capital sequences (e.g. `HTMLParser` → `html_parser`)
/// by inserting an underscore before the last capital of each all-caps run
/// before applying the standard lowercase→uppercase transition rule.
///
/// Examples:
///   `'PetStore'`   → `'pet_store'`
///   `'HTMLParser'` → `'html_parser'`
///   `'MyModel'`    → `'my_model'`
///
/// Do NOT use this for tags — use [tagToSnake] for tag → filename conversion.
String toSnakeCase(String className) =>
    className
        .replaceAllMapped(
          RegExp(r'([A-Z]+)([A-Z][a-z])'),
          (m) => '${m[1]!.toLowerCase()}_${m[2]!.toLowerCase()}',
        )
        .replaceAllMapped(
          RegExp(r'(?<=[a-z\d])([A-Z])'),
          (m) => '_${m[1]!.toLowerCase()}',
        )
        .toLowerCase();

/// Converts an OpenAPI tag to a snake_case filename fragment (space/hyphen →
/// underscore, full lowercase).
///
/// Tags are not PascalCase class names; do not use this for converting Dart
/// class names to filenames — use [toSnakeCase] for that purpose.
///
/// Examples:
///   `'PetStore'`   → `'petstore'`
///   `'pet store'`  → `'pet_store'`
///   `'pet-store'`  → `'pet_store'`
String tagToSnake(String tag) =>
    tag.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');

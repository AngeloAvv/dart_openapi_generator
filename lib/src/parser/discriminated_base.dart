import '../model/openapi_parse_exception.dart';
import '../model/schema_object.dart';
import 'ref_resolver.dart';
import 'source_map.dart';

/// Turns every component object schema that declares a `discriminator` and is
/// extended through `allOf` into a [OneOfSchema] over its subtypes.
///
/// OpenAPI's inheritance-style polymorphism puts the `discriminator` on the
/// base object, and the subtypes extend it with `allOf`. Decoding the base must
/// dispatch to the subtype the discriminator names, so the base is generated
/// like a `oneOf` union: a sealed class the subtypes implement. The subtypes
/// keep the properties they inherit, since the `allOf` members still hold the
/// original base object.
///
/// [rawSchemas] are the component schemas as written in the spec, where the
/// `discriminator` is read from. A base nobody extends stays an object.
/// [extendsRef] tells a `$ref` with keywords beside it from an alias.
Map<String, SchemaObject> promoteDiscriminatedBases(
  Map<String, SchemaObject> schemas,
  Map<String, dynamic> rawSchemas, [
  SourceMap? sourceMap,
  bool Function(Map raw)? extendsRef,
]) {
  // Whether the component [raw] is only another name for the one it references.
  bool isAlias(Object? raw) =>
      raw is Map && raw[r'$ref'] is String && !(extendsRef?.call(raw) ?? false);
  final promoted = <String, SchemaObject>{};
  // A composition that wraps a single schema takes that schema's name (the
  // nullable `$ref` wrapper), so `Dog: {allOf: [{$ref: Animal}]}` is parsed as
  // `Animal`. As a subtype it has to be `Dog`: the component key is its name.
  final identified = <String, SchemaObject>{};
  for (final MapEntry(key: name, value: schema) in schemas.entries) {
    final raw = rawSchemas[name];
    final discriminator = raw is Map ? raw['discriminator'] : null;
    if (schema is! ObjectSchema ||
        schema.name != name ||
        discriminator is! Map ||
        discriminator['propertyName'] is! String) {
      continue;
    }
    // A mapping of the base to itself is no subtype: decoding it through the
    // base would never end, so it is left out and its value is unknown.
    final mapping = _mapping(discriminator['mapping'], name);
    final extending = [
      for (final MapEntry(key: other, value: candidate) in schemas.entries)
        if (other != name &&
            candidate is AllOfSchema &&
            _extends(candidate, name, Set<SchemaObject>.identity()))
          other,
    ]..sort();

    // A default has to be a schema extending the base: naming the base itself
    // would decode through it forever.
    final rawDefault = discriminator['defaultMapping'];
    String? defaultName;
    if (rawDefault is String) {
      defaultName = _specName(rawDefault);
      if (defaultName == name || !extending.contains(defaultName)) {
        final pointer =
            '/components/schemas/${_encode(name)}/discriminator/defaultMapping';
        throw OpenApiParseException(
          '"discriminator.defaultMapping" names "$rawDefault", which is not a '
          'schema extending "$name" through allOf. Point it at a subtype or '
          'remove it.',
          jsonPointer: '#$pointer',
          sourceSpan: sourceMap?.spanAt(pointer),
        );
      }
      // An alias of a subtype is that subtype: it takes the subtype's name so
      // the default and a mapping entry for the subtype share one variant.
      final seen = <String>{defaultName};
      var hop = rawSchemas[defaultName];
      while (hop is Map && isAlias(hop)) {
        final next = _specName(hop[r'$ref'] as String);
        if (!seen.add(next) || !extending.contains(next)) break;
        defaultName = next;
        hop = rawSchemas[next];
      }
    }

    // Every schema extending the base is a variant, and `mapping` only adds
    // values to their names. An alias of a variant is no other one.
    final targets = [
      if (mapping != null)
        for (final target in mapping.values) _specName(target),
      // The default already carries the name of what it is an alias of.
      if (defaultName != null) defaultName,
      for (final other in extending)
        if (mapping == null || !isAlias(rawSchemas[other])) other,
    ];
    final variants = <SchemaObject>[];
    final named = <String, SchemaObject>{};
    for (final target in targets.toSet()) {
      final variant = _named(schemas[target], target);
      if (variant != null && !variants.contains(variant)) {
        variants.add(variant);
        named[target] = variant;
      }
    }
    if (variants.isEmpty || extending.isEmpty) continue;

    identified.addAll(named);
    promoted[name] = OneOfSchema(
      name: name,
      description: schema.description,
      isNullable: schema.isNullable,
      variants: variants,
      discriminatorPropertyName: discriminator['propertyName'] as String,
      discriminatorMapping: mapping,
      discriminatorDefaultMapping:
          named.containsKey(defaultName) ? defaultName : null,
    );
  }
  return {
    for (final e in schemas.entries)
      e.key: promoted[e.key] ?? identified[e.key] ?? e.value,
  };
}

/// [schema] under the name [name], when it is a composition named after
/// something else.
SchemaObject? _named(SchemaObject? schema, String name) => switch (schema) {
  AllOfSchema() when schema.name != name => AllOfSchema(
    name: name,
    description: schema.description,
    isNullable: schema.isNullable,
    schemas: schema.schemas,
  ),
  _ => schema,
};

/// Whether [schema] has the component [base] among its `allOf` members, at any
/// depth. Each schema is visited once, however many paths lead to it.
bool _extends(AllOfSchema schema, String base, Set<SchemaObject> visited) {
  if (!visited.add(schema)) return false;
  return schema.schemas.any(
    (member) => switch (member) {
      ObjectSchema() => member.name == base,
      AllOfSchema() => member.name == base || _extends(member, base, visited),
      _ => false,
    },
  );
}

/// The mapping without the entries that point back at [base].
Map<String, String>? _mapping(Object? raw, String base) {
  if (raw is! Map) return null;
  return {
    for (final e in raw.entries)
      if (_specName(e.value.toString()) != base)
        e.key.toString(): e.value.toString(),
  };
}

/// The schema name a reference or bare name stands for, percent-decoded the
/// way [RefResolver] decodes the references it resolves.
String _specName(String reference) =>
    RefResolver.canonical(reference).split('/').last;

String _encode(String segment) =>
    segment.replaceAll('~', '~0').replaceAll('/', '~1');

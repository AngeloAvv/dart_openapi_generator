import '../model/schema_object.dart';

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
Map<String, SchemaObject> promoteDiscriminatedBases(
  Map<String, SchemaObject> schemas,
  Map<String, dynamic> rawSchemas,
) {
  final promoted = <String, SchemaObject>{};
  for (final MapEntry(key: name, value: schema) in schemas.entries) {
    final raw = rawSchemas[name];
    final discriminator = raw is Map ? raw['discriminator'] : null;
    if (schema is! ObjectSchema ||
        schema.name != name ||
        discriminator is! Map ||
        discriminator['propertyName'] is! String) {
      continue;
    }
    final mapping = _mapping(discriminator['mapping']);
    final extending = [
      for (final MapEntry(key: other, value: candidate) in schemas.entries)
        if (other != name &&
            candidate is AllOfSchema &&
            candidate.name == other &&
            _extends(candidate, name))
          other,
    ]..sort();

    // The mapped schemas decide when there is a mapping, otherwise every
    // schema extending the base is a variant named after itself.
    final targets = [
      if (mapping != null) ...[
        for (final target in mapping.values)
          if (_specName(target) != name) _specName(target),
      ] else
        ...extending,
    ];
    final variants = <SchemaObject>[];
    for (final target in targets.toSet()) {
      final variant = schemas[target];
      if (variant != null && !variants.contains(variant)) {
        variants.add(variant);
      }
    }
    if (variants.isEmpty || extending.isEmpty) continue;

    promoted[name] = OneOfSchema(
      name: name,
      description: schema.description,
      isNullable: schema.isNullable,
      variants: variants,
      discriminatorPropertyName: discriminator['propertyName'] as String,
      discriminatorMapping: mapping,
    );
  }
  return {for (final e in schemas.entries) e.key: promoted[e.key] ?? e.value};
}

/// Whether [schema] has the component [base] among its `allOf` members, at any
/// depth.
bool _extends(AllOfSchema schema, String base) => schema.schemas.any(
  (member) => switch (member) {
    ObjectSchema() => member.name == base,
    AllOfSchema() => member.name == base || _extends(member, base),
    _ => false,
  },
);

Map<String, String>? _mapping(Object? raw) {
  if (raw is! Map) return null;
  return {for (final e in raw.entries) e.key.toString(): e.value.toString()};
}

String _specName(String reference) => reference.split('/').last;

import 'schema_object.dart';

/// The result of flattening an [AllOfSchema] into the members of one object.
class FlattenedAllOf {
  /// Properties by spec name, in declaration order; the first occurrence of a
  /// name wins.
  final Map<String, SchemaProperty> properties;

  /// Names declared `required` by any member, at any depth.
  final Set<String> required;

  /// The merged `additionalProperties`: a [SchemaObject] when a member types
  /// it, `true` when a member allows free-form values, `null` otherwise.
  final Object? additionalProperties;

  /// Members that cannot be merged into an object (a `oneOf`, an array, a
  /// primitive, an enum, ...). Their content is not part of [properties].
  final List<SchemaObject> unmerged;

  /// Properties declared with a different type by several members.
  final List<String> conflicts;

  const FlattenedAllOf({
    required this.properties,
    required this.required,
    required this.additionalProperties,
    required this.unmerged,
    required this.conflicts,
  });
}

/// Flattens [schema] into a single set of properties.
///
/// Members that are objects are merged; members that are themselves `allOf`
/// compositions (a `$ref` to a parent that extends another schema) are
/// flattened recursively, so a chain C → B → A carries the properties and
/// `required` names of every ancestor.
FlattenedAllOf flattenAllOf(AllOfSchema schema) {
  final properties = <String, SchemaProperty>{};
  final required = <String>{};
  final unmerged = <SchemaObject>[];
  final conflicts = <String>[];
  Object? additionalProperties;

  void merge(AllOfSchema composition) {
    for (final member in composition.schemas) {
      switch (member) {
        case ObjectSchema():
          for (final prop in member.properties) {
            final existing = properties[prop.specName];
            if (existing == null) {
              properties[prop.specName] = prop;
            } else if (_conflicts(existing.schema, prop.schema)) {
              conflicts.add(prop.specName);
            }
          }
          required.addAll(member.required);
          final extra = member.additionalProperties;
          if (extra is SchemaObject) {
            if (additionalProperties is! SchemaObject) {
              additionalProperties = extra;
            }
          } else if (extra == true && additionalProperties == null) {
            additionalProperties = true;
          }
        case AllOfSchema():
          merge(member);
        default:
          unmerged.add(member);
      }
    }
  }

  merge(schema);
  return FlattenedAllOf(
    properties: properties,
    required: required,
    additionalProperties: additionalProperties,
    unmerged: unmerged,
    conflicts: conflicts,
  );
}

// Compared structurally: two primitives share a runtimeType but not a Dart
// type when their primitiveType differs.
bool _conflicts(SchemaObject a, SchemaObject b) =>
    a.runtimeType != b.runtimeType ||
    (a is PrimitiveSchema &&
        b is PrimitiveSchema &&
        a.primitiveType != b.primitiveType);

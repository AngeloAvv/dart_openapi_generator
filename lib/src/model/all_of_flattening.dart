import 'schema_object.dart';

/// The result of flattening an [AllOfSchema] into the members of one object.
class FlattenedAllOf {
  /// Properties by spec name, in declaration order; the first occurrence of a
  /// name wins.
  final Map<String, SchemaProperty> properties;

  /// Names declared `required` by any member, at any depth.
  final Set<String> required;

  /// The first typed `additionalProperties` wins, followed by `true`, then
  /// `false`. A null value means no member declared the keyword.
  final Object? additionalProperties;

  /// Members that cannot be merged into an object (a `oneOf`, an array, a
  /// primitive, an enum, ...). Their content is not part of [properties].
  final List<SchemaObject> unmerged;

  /// The [unmerged] members that [flattenAllOf]'s argument is responsible for
  /// reporting: those declared on it or on an inline (unnamed) nested
  /// composition. A member reached through a named `allOf` is reported by that
  /// schema's own model, so it is left out here to avoid a duplicate warning.
  /// [direct] flags the ones that are members of the argument itself.
  final List<({SchemaObject member, bool direct})> reportable;

  /// Properties declared with a different type by several members.
  final List<String> conflicts;

  const FlattenedAllOf({
    required this.properties,
    required this.required,
    required this.additionalProperties,
    required this.unmerged,
    required this.reportable,
    required this.conflicts,
  });
}

/// Flattens [schema] into a single set of properties.
///
/// Members that are objects are merged; members that are themselves `allOf`
/// compositions (a `$ref` to a parent that extends another schema) are
/// flattened recursively, so a chain C → B → A carries the properties and
/// `required` names of every ancestor.
///
/// A nested composition has a model of its own, which reports its unmergeable
/// members, when [hasOwnModel] says so; by default, when it is named. A name
/// does not prove it: the parser gives an inline `allOf` that wraps a single
/// `$ref` the name of that target.
FlattenedAllOf flattenAllOf(
  AllOfSchema schema, {
  bool Function(AllOfSchema composition)? hasOwnModel,
}) {
  final owned = hasOwnModel ?? (AllOfSchema c) => c.name != null;
  final properties = <String, SchemaProperty>{};
  final required = <String>{};
  final unmerged = <SchemaObject>[];
  final reportable = <({SchemaObject member, bool direct})>[];
  final merged = Set<AllOfSchema>.identity();
  final conflicts = <String>[];
  Object? additionalProperties;
  // The default of each property, an explicit null included, and how deep in
  // inherited schemas it is declared.
  final defaults = <String, ({int depth, Object? value})>{};

  void merge(
    AllOfSchema composition, {
    required bool reported,
    required int depth,
  }) {
    // A composition reachable by several paths contributes once: the first
    // visit, in declaration order, already set every property and conflict.
    if (!merged.add(composition)) return;
    for (final member in composition.schemas) {
      switch (member) {
        case ObjectSchema():
          final level = depth + (member.name == null ? 0 : 1);
          for (final prop in member.properties) {
            final value = prop.constraints['default'];
            if (value != null || prop.constraints['nullDefault'] == true) {
              // The nearest declaration wins; a null among equals.
              final found = defaults[prop.specName];
              if (found == null ||
                  level < found.depth ||
                  level == found.depth && value == null) {
                defaults[prop.specName] = (depth: level, value: value);
              }
            }
            final existing = properties[prop.specName];
            if (existing == null) {
              properties[prop.specName] = prop;
            } else {
              if (_conflicts(existing.schema, prop.schema)) {
                conflicts.add(prop.specName);
              }
              // The first declaration supplies the schema; the flags of every
              // declaration apply, whatever the order of the members.
              properties[prop.specName] = SchemaProperty(
                specName: existing.specName,
                schema: existing.schema,
                isRequired: existing.isRequired,
                constraints: {
                  ...existing.constraints,
                  // A reason says more than the bare flag.
                  if (prop.constraints['deprecated'] case final value?
                      when value is String ||
                          !existing.constraints.containsKey('deprecated'))
                    'deprecated': value,
                },
                isReadOnly: existing.isReadOnly || prop.isReadOnly,
                isWriteOnly: existing.isWriteOnly || prop.isWriteOnly,
                description: existing.description ?? prop.description,
              );
            }
          }
          required.addAll(member.required);
          final extra = member.additionalProperties;
          if (extra is SchemaObject) {
            if (additionalProperties is! SchemaObject) {
              additionalProperties = extra;
            }
          } else if (extra == true && additionalProperties is! SchemaObject) {
            additionalProperties = true;
          } else if (extra == false) {
            additionalProperties ??= false;
          }
        case AllOfSchema():
          merge(
            member,
            reported: reported && !owned(member),
            depth: depth + (member.name == null ? 0 : 1),
          );
        default:
          unmerged.add(member);
          if (reported) {
            reportable.add((member: member, direct: composition == schema));
          }
      }
    }
  }

  merge(schema, reported: true, depth: 0);
  for (final MapEntry(key: name, value: (depth: _, :value))
      in defaults.entries) {
    final property = properties[name]!;
    properties[name] = SchemaProperty(
      specName: property.specName,
      schema: property.schema,
      isRequired: property.isRequired,
      constraints: {
        for (final MapEntry(:key, value: constraint)
            in property.constraints.entries)
          if (key != 'default' && key != 'nullDefault') key: constraint,
        if (value != null) 'default': value else 'nullDefault': true,
      },
      isReadOnly: property.isReadOnly,
      isWriteOnly: property.isWriteOnly,
      description: property.description,
    );
  }
  return FlattenedAllOf(
    properties: properties,
    required: required,
    additionalProperties: additionalProperties,
    unmerged: unmerged,
    reportable: reportable,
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

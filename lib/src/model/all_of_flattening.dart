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
  final unions = Set<OneOfSchema>.identity();
  final conflicts = <String>[];
  Object? additionalProperties;

  void merge(AllOfSchema composition, {required bool reported}) {
    // A composition reachable by several paths contributes once: the first
    // visit, in declaration order, already set every property and conflict.
    if (!merged.add(composition)) return;
    for (final member in composition.schemas) {
      switch (member) {
        case ObjectSchema():
          for (final prop in member.properties) {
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
          merge(member, reported: reported && !owned(member));
        // Extending a union brings what is declared beside it.
        case OneOfSchema(shared: [_, ...]):
          if (unions.add(member)) {
            merge(AllOfSchema(schemas: member.shared), reported: false);
          }
          if (reported) {
            reportable.add((member: member, direct: composition == schema));
          }
        default:
          unmerged.add(member);
          if (reported) {
            reportable.add((member: member, direct: composition == schema));
          }
      }
    }
  }

  merge(schema, reported: true);
  for (final MapEntry(key: name, :value) in _nearestDefaults(schema).entries) {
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

/// The default of each property [schema] merges, an explicit null included:
/// the one declared the fewest named schemas away, whatever the order of the
/// members. Among equals a null wins, then the first declaration.
///
/// The walk goes one level of named schemas at a time, so that a composition
/// reachable by several paths counts at its shortest distance.
Map<String, Object?> _nearestDefaults(AllOfSchema schema) {
  final defaults = <String, Object?>{};
  final visited = Set<SchemaObject>.identity();
  var level = <SchemaObject>[schema];
  while (level.isNotEmpty) {
    final found = <String, Object?>{};
    final next = <SchemaObject>[];

    void collect(SchemaObject declaration) {
      if (!visited.add(declaration)) return;
      if (declaration is ObjectSchema) {
        for (final SchemaProperty(:specName, :constraints)
            in declaration.properties) {
          final value = constraints['default'];
          if (constraints['nullDefault'] == true) {
            found[specName] = null;
          } else if (value != null) {
            found.putIfAbsent(specName, () => value);
          }
        }
      } else {
        final members = switch (declaration) {
          AllOfSchema(:final schemas) => schemas,
          OneOfSchema(:final shared) => shared,
          _ => const <SchemaObject>[],
        };
        for (final member in members) {
          if (member.name == null || _isTransparent(member)) {
            collect(member);
          } else {
            next.add(member);
          }
        }
      }
    }

    level.forEach(collect);
    for (final MapEntry(:key, :value) in found.entries) {
      defaults.putIfAbsent(key, () => value);
    }
    level = next;
  }
  return defaults;
}

/// Whether [schema] is an `allOf` around a single `$ref`, which the parser
/// gives the name of its target.
bool _isTransparent(SchemaObject schema) =>
    schema is AllOfSchema &&
    schema.schemas.length == 1 &&
    schema.schemas.single.name == schema.name;

// Compared structurally: two primitives share a runtimeType but not a Dart
// type when their primitiveType differs.
bool _conflicts(SchemaObject a, SchemaObject b) =>
    a.runtimeType != b.runtimeType ||
    (a is PrimitiveSchema &&
        b is PrimitiveSchema &&
        a.primitiveType != b.primitiveType) ||
    declaresMore(b, than: a);

/// Whether the object [schema] has properties that the object [than] lacks: a
/// class made of [than] would drop them.
bool declaresMore(SchemaObject schema, {required SchemaObject than}) {
  if (schema is! ObjectSchema || than is! ObjectSchema) return false;
  final names = {for (final p in than.properties) p.specName};
  return schema.properties.any((p) => !names.contains(p.specName));
}

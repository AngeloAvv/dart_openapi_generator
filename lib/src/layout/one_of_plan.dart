import '../model/all_of_flattening.dart';
import '../model/schema_object.dart';
import '../model/spec_document.dart';
import '../name_registry/name_converter.dart';

/// One branch of a `oneOf`, classified once for the whole pipeline.
///
/// [index] is the branch's position in `OneOfSchema.variants`, preserved so
/// that generated names (`<Wrapper>Variant<index>`) stay
/// stable when a branch in the middle is skipped.
sealed class OneOfBranch {
  final int index;

  const OneOfBranch(this.index);
}

/// A `$ref` branch pointing at a class-shaped component that exists in
/// `#/components/schemas`.
///
/// The component is reused as-is: it is declared once, in the wrapper's
/// library, and gains an `implements <Wrapper>` clause.
final class ReusedRefBranch extends OneOfBranch {
  /// The component's own spec name — already registered in [NameRegistry].
  final String specName;

  final SchemaObject schema;

  const ReusedRefBranch(super.index, this.specName, this.schema);
}

/// An anonymous inline `object` branch, emitted as a `<Wrapper>Variant<index>`
/// subclass of the wrapper.
final class InlineObjectBranch extends OneOfBranch {
  /// Synthesised spec name, unique across the document.
  final String specName;

  final ObjectSchema schema;

  const InlineObjectBranch(super.index, this.specName, this.schema);
}

/// A branch that cannot implement the wrapper — an array, a primitive, an
/// enum, or any named non-class-shaped component.
///
/// It is emitted as a generated class holding the decoded payload in a single
/// `value` field. A wrapper with at least one of these decodes from a raw
/// payload rather than from a JSON object (see [OneOfPlan.isPolymorphic]).
final class ValueBranch extends OneOfBranch {
  /// Synthesised spec name, unique across the document.
  final String specName;

  final SchemaObject schema;

  const ValueBranch(super.index, this.specName, this.schema);
}

/// A branch that contributes nothing to the generated code: a `$ref` cycle, or
/// a `$ref` whose target is not a component schema.
///
/// [reason] is the ready-to-emit advisory message; the generator forwards it
/// verbatim to its `onWarning` sink.
final class SkippedBranch extends OneOfBranch {
  final String reason;

  const SkippedBranch(super.index, this.reason);
}

/// The single source of truth for how every `oneOf` branch in a document is
/// treated.
///
/// The same four-way decision — reuse the referenced component, emit an inline
/// subclass, wrap a non-object payload in a value class, or skip the branch —
/// used to be written by hand in the name registry, in [ModelLayout] and twice
/// in `ModelGenerator`. Those copies could (and did) disagree, which is how a
/// `$ref` outside `#/components/schemas` reached the registry and crashed the
/// build with an internal `StateError`. Classification now happens exactly
/// once, here, and everything downstream reads the result.
///
/// Build order for a document is therefore:
/// [OneOfPlan.build] → `buildNameRegistry` → [ModelLayout.build] → generators.
final class OneOfPlan {
  final Map<String, List<OneOfBranch>> _branchesByWrapper;
  final Map<String, String> _synthesizedSources;
  final Map<String, String> _unknownVariants;

  const OneOfPlan._(
    this._branchesByWrapper,
    this._synthesizedSources,
    this._unknownVariants,
  );

  /// Classifies every `oneOf` branch in [document].
  ///
  /// Wrappers are visited in sorted order so that the synthesised names — and
  /// therefore the disambiguation suffixes below — never depend on the order
  /// the schemas happen to appear in the spec.
  ///
  /// [lenientWrappers] are the spec names of the unions whose `fromJson` falls
  /// back to an `Unknown<Name>` variant on an unrecognised discriminator value
  /// (see [unknownVariantOf]). Their names are reserved after every other
  /// synthesised name, so turning the option on never renames a class that
  /// was already generated. A name that is not a `oneOf` with a
  /// `discriminator` is ignored: reporting it is the caller's job, it knows
  /// where the name came from.
  ///
  /// [reservedNames] are Dart class names generated outside the models (the
  /// services and the client) that an `Unknown<Name>` variant must not take:
  /// all of them are exported from the same barrel. They only constrain the
  /// `Unknown<Name>` names, so no other synthesised name changes.
  factory OneOfPlan.build(
    SpecDocument document, {
    Set<String> lenientWrappers = const {},
    Set<String> reservedNames = const {},
  }) {
    // Every Dart class name the user's own schemas already claim. Comparison
    // happens on the PascalCase form because that is what actually collides in
    // the generated code: `foo_string` and `FooString` are one class name.
    final claimed = <String>{
      for (final key in document.schemas.keys) toPascalCase(key),
    };

    /// Reserves [base], appending `2`, `3`, … until the PascalCase form is
    /// free. The synthesised name is ours, not the user's: it yields to a real
    /// component rather than failing the build over a name the user cannot
    /// find anywhere in their spec.
    String claim(String base, {Set<String> reserved = const {}}) {
      var candidate = base;
      var attempt = 1;
      while (reserved.contains(toPascalCase(candidate)) ||
          !claimed.add(toPascalCase(candidate))) {
        attempt++;
        candidate = '$base$attempt';
      }
      return candidate;
    }

    final branchesByWrapper = <String, List<OneOfBranch>>{};
    final synthesizedSources = <String, String>{};

    final wrapperNames =
        document.schemas.entries
            .where((e) => e.value is OneOfSchema)
            .map((e) => e.key)
            .toList()
          ..sort();

    for (final wrapper in wrapperNames) {
      final schema = document.schemas[wrapper]! as OneOfSchema;
      final branches = <OneOfBranch>[];

      for (var i = 0; i < schema.variants.length; i++) {
        final declared = schema.variants[i];
        // Keywords beside a `$ref` wrap it in a one-member `allOf`: around a
        // value, that is the value, not a class of its own.
        final variant = switch (aliasTarget(declared)) {
          final target
              when target is EnumSchema ||
                  target is PrimitiveSchema ||
                  target is ArraySchema =>
            target,
          _ => declared,
        };
        final sourceIndex = schema.sourceIndices?[i] ?? i;

        if (isCyclicRef(variant)) {
          branches.add(
            SkippedBranch(
              i,
              '${schema.keyword} variant $sourceIndex of "$wrapper" is a cyclic reference; '
              'skipped.',
            ),
          );
          continue;
        }

        final refName = variant.name;
        if (refName != null && _isClassShaped(variant)) {
          if (document.schemas.containsKey(refName)) {
            branches.add(ReusedRefBranch(i, refName, variant));
          } else {
            branches.add(
              SkippedBranch(
                i,
                '${schema.keyword} variant $sourceIndex of "$wrapper" resolves to "$refName", '
                'which '
                'is not a schema under #/components/schemas; the branch is '
                'skipped and will not be decodable. Move the referenced schema '
                'into components/schemas.',
              ),
            );
          }
          continue;
        }

        final specName = claim(
          variant is ObjectSchema
              ? '${wrapper}Variant$i'
              : '$wrapper${_typeSuffix(variant, i, wrapper)}',
        );
        synthesizedSources[specName] =
            '#/components/schemas/$wrapper/${schema.keyword}/$sourceIndex';
        branches.add(
          variant is ObjectSchema
              ? InlineObjectBranch(i, specName, variant)
              : ValueBranch(i, specName, variant),
        );
      }

      branchesByWrapper[wrapper] = List.unmodifiable(branches);
    }

    final unknownVariants = <String, String>{};
    for (final wrapper in wrapperNames) {
      final schema = document.schemas[wrapper]! as OneOfSchema;
      // Only a discriminator lookup can meet a value it does not know.
      // A `defaultMapping` catches them all, so there is nothing unknown.
      if (!lenientWrappers.contains(wrapper) ||
          schema.discriminatorPropertyName == null ||
          schema.discriminatorDefaultMapping != null) {
        continue;
      }
      final specName = claim(
        'Unknown${toPascalCase(wrapper)}',
        reserved: reservedNames,
      );
      synthesizedSources[specName] =
          '#/components/schemas/$wrapper/discriminator';
      unknownVariants[wrapper] = specName;
    }

    return OneOfPlan._(
      Map.unmodifiable(branchesByWrapper),
      Map.unmodifiable(synthesizedSources),
      Map.unmodifiable(unknownVariants),
    );
  }

  /// Spec names of every `oneOf` wrapper in the document, sorted.
  List<String> get wrapperSpecNames => _branchesByWrapper.keys.toList()..sort();

  /// The classified branches of [wrapperSpecName], in spec order. Empty for a
  /// schema that is not a `oneOf`.
  List<OneOfBranch> branchesOf(String wrapperSpecName) =>
      _branchesByWrapper[wrapperSpecName] ?? const [];

  /// Synthesised spec name → the JSON pointer it was derived from.
  ///
  /// Consumed by `buildNameRegistry`, which registers these alongside the
  /// user's own schema names. Every name here is already guaranteed unique
  /// against the document's schema keys.
  Map<String, String> get synthesizedSpecNames => _synthesizedSources;

  /// Spec name of the `Unknown<Name>` variant of [wrapperSpecName], or `null`
  /// when the union is strict (the default).
  ///
  /// Registered with the name registry like any synthesised branch, and
  /// declared in the wrapper's own library.
  String? unknownVariantOf(String wrapperSpecName) =>
      _unknownVariants[wrapperSpecName];

  /// The variants of [wrapperSpecName] a payload can decode into, by spec name,
  /// in the order a discriminator-less `fromJson` tries them:
  /// most specific first.
  ///
  /// "Specificity" is the shape of the variant's JSON object: first its number of
  /// **required** properties, then its number of declared properties. Value-held
  /// branches (arrays, primitives, enums) count as zero on both and therefore
  /// sort last, which is what we want — they accept the payloads no object
  /// variant claimed.
  ///
  /// The order must be **descending** because the generated dispatch keeps the
  /// first variant that decodes without throwing, and a narrow variant accepts
  /// every payload of a wider one: `Customer{id}` ⊂ `Driver{id, license}`, so
  /// trying `Customer` first would swallow every `Driver`. Descending order makes
  /// the wider variant win, which is the only choice that can ever be right when
  /// one variant's required set is a subset of another's.
  ///
  /// The tie-break is the variant's original index, i.e. the order the variants are
  /// declared in the spec. It has to be explicit: [List.sort] is not stable, so
  /// without it two same-shaped variants could swap between runs and change the
  /// generated file for an unchanged spec.
  ///
  /// Cases that stay ambiguous by design: two variants with the same required
  /// set and the same property count are decided by declaration order alone, and
  /// a payload carrying extra unknown keys still matches whichever variant
  /// tolerates it first. Both are unresolvable from the shape of the schema — the
  /// spec-level fix is `discriminator.propertyName`, and the generated dartdoc
  /// says so.
  List<String> decodeOrder(String wrapperSpecName) {
    final variants = [
      for (final branch in branchesOf(wrapperSpecName))
        ...switch (branch) {
          ReusedRefBranch(:final specName, :final SchemaObject schema) ||
          InlineObjectBranch(
            :final specName,
            :final SchemaObject schema,
          ) => [(specName, branch.index, _schemaShape(schema))],
          ValueBranch(:final specName) => [
            (specName, branch.index, (required: 0, total: 0)),
          ],
          SkippedBranch() => const <(String, int, _Shape)>[],
        },
    ]..sort((a, b) {
      final byRequired = b.$3.required.compareTo(a.$3.required);
      if (byRequired != 0) return byRequired;
      final byTotal = b.$3.total.compareTo(a.$3.total);
      return byTotal != 0 ? byTotal : a.$2.compareTo(b.$2);
    });
    return [for (final (specName, _, _) in variants) specName];
  }

  /// Whether [wrapperSpecName] has a branch that is not a JSON object.
  ///
  /// Such a union cannot promise `Map<String, dynamic>` from `toJson`, so the
  /// generated wrapper and the service call sites widen to `Object?`.
  bool isPolymorphic(String wrapperSpecName) =>
      _anyValueBranch(wrapperSpecName, (_) => true);

  /// Whether [wrapperSpecName] has an untyped branch, which holds `null`.
  bool admitsNull(String wrapperSpecName) =>
      _anyValueBranch(wrapperSpecName, (b) => isUntypedSchema(b.schema));

  /// Whether a value branch of [wrapperSpecName], or of the unions among its
  /// branches, passes [test].
  bool _anyValueBranch(
    String wrapperSpecName,
    bool Function(ValueBranch) test, [
    Set<String>? seen,
  ]) {
    final visited = seen ?? <String>{};
    if (!visited.add(wrapperSpecName)) return false;
    return branchesOf(wrapperSpecName).any(
      (branch) => switch (branch) {
        ValueBranch() => test(branch),
        ReusedRefBranch(:final specName) => _anyValueBranch(
          specName,
          test,
          visited,
        ),
        _ => false,
      },
    );
  }
}

/// Whether [schema] can be declared as a Dart class that `implements` a sealed
/// wrapper. Enums, arrays and primitives cannot, so they are held by value.
bool _isClassShaped(SchemaObject schema) =>
    !isUntypedSchema(schema) &&
    (schema is ObjectSchema || schema is AllOfSchema || schema is OneOfSchema);

/// Name fragment appended to the wrapper name for a value-held branch:
/// `String`, `Int`, `Double`, `Bool`, `DateTime`, `Date`, `Uri`, `<Item>List`, or the
/// component's own name when the branch is a named `$ref`. A class named after
/// this branch of [wrapper] does not repeat the name of the wrapper.
String _typeSuffix(SchemaObject schema, int index, String wrapper) {
  if (schema.name case final name?) {
    final own = '${toPascalCase(wrapper)}Variant$index';
    return toPascalCase(name).startsWith(own) ? 'Variant$index' : name;
  }
  return switch (schema) {
    ArraySchema() => '${_typeSuffix(schema.items, index, wrapper)}List',
    PrimitiveSchema() => switch (schema.primitiveType) {
      'string' => switch (schema.format) {
        'date-time' => 'DateTime',
        'date' => 'Date',
        'uri' || 'uri-reference' => 'Uri',
        base64Format || base64UrlFormat => 'Bytes',
        _ => 'String',
      },
      'integer' => 'Int',
      'number' => 'Double',
      numericPrimitiveType => 'Num',
      'boolean' => 'Bool',
      _ => 'Variant$index',
    },
    _ => 'Variant$index',
  };
}

typedef _Shape = ({int required, int total});

/// Number of required and declared properties of a schema, used to order
/// the variants a discriminator-less `fromJson` tries.
_Shape _schemaShape(SchemaObject schema) {
  if (schema is ObjectSchema) {
    return (required: schema.required.length, total: schema.properties.length);
  }
  if (schema is AllOfSchema) {
    // A property several members declare counts once.
    final flat = flattenAllOf(schema);
    return (required: flat.required.length, total: flat.properties.length);
  }
  if (schema is OneOfSchema) {
    // A union accepts any of its branches, so the payload it is guaranteed
    // to require is the narrowest one: the minimum required count across
    // branches. The total is the widest branch, since that is the most a
    // payload of this union can carry. Without this a nested union scored
    // (0, 0) and was always tried last among the class-shaped branches.
    int? req;
    var total = 0;
    for (final variant in schema.variants) {
      if (isCyclicRef(variant)) continue;
      final shape = _schemaShape(variant);
      req =
          req == null
              ? shape.required
              : (shape.required < req ? shape.required : req);
      if (shape.total > total) total = shape.total;
    }
    return (required: req ?? 0, total: total);
  }
  return (required: 0, total: 0);
}

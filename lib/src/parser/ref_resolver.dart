import 'package:path/path.dart' as p;

import '../model/openapi_parse_exception.dart';
import '../model/schema_object.dart';
import '../name_registry/name_converter.dart';
import 'local_documents.dart';
import 'schema_parser.dart';
import 'source_map.dart';

/// Resolves local `$ref` pointers in an OpenAPI document.
///
/// Implements eager resolution: all `$ref` values in `components/schemas`
/// are resolved before [SpecParser] returns the [SpecDocument].
///
/// Uses two data structures for cycle detection:
///   - [_resolved]: memoization cache — each pointer resolved at most once.
///   - [_inProgress]: in-flight set — pointer present while being resolved.
///
/// When a pointer is found in [_inProgress], a [_CyclicRefSchema] sentinel
/// is returned immediately, breaking the cycle. Generators check for this
/// sentinel and emit `late` or nullable Dart fields for recursive types.
///
/// One instance per parse invocation. Not thread-safe; not reusable.
final class RefResolver {
  final Map<String, dynamic> _document;
  final SourceMap _sourceMap;
  late final SchemaParser _schemaParser;

  final _resolved = <String, SchemaObject>{};
  final _inProgress = <String>{};

  /// Components rebuilt after they were first parsed, by pointer. Plain
  /// references resolve to them; the members of an `allOf` keep resolving to
  /// the original in [_resolved].
  final _replaced = <String, SchemaObject>{};

  /// The spec name given to each non-component target, by pointer.
  final _pointerNames = <String, String>{};

  /// The schemas reached through a pointer that is not a component schema
  /// (`#/components/schemas/Order/$defs/Address`), by the name they were
  /// given: they are generated like component schemas.
  final _pointerSchemas = <String, SchemaObject>{};

  /// Those of [_pointerSchemas] that are deprecated, with their description.
  final _pointerDeprecations = <String, String?>{};

  final LocalDocuments? documents;

  RefResolver(this._document, this._sourceMap, {this.documents});

  /// The canonical form of the same-document reference [ref]: its fragment
  /// percent-decoded (RFC 6901 §6), with `~0`/`~1` escaping kept, so it is a
  /// plain JSON Pointer like the ones in the [SourceMap]. Use it wherever a
  /// reference serves as an identity or an error location. A fragment with a
  /// malformed escape (`%zz`, or bytes that are not UTF-8) is returned as is;
  /// it then fails to resolve with the usual parse error.
  static String canonical(String ref) {
    if (!ref.startsWith('#')) return ref;
    try {
      return '#${Uri.decodeComponent(ref.substring(1))}';
    } on ArgumentError {
      return ref;
    } on FormatException {
      return ref;
    }
  }

  /// The schemas reached through a `$ref` pointer that is not a component
  /// schema, by their spec name. The caller registers them next to the
  /// component schemas.
  Map<String, SchemaObject> get pointerSchemas =>
      Map.unmodifiable(_pointerSchemas);

  /// The deprecated [pointerSchemas], with their description.
  Map<String, String?> get pointerDeprecations =>
      Map.unmodifiable(_pointerDeprecations);

  /// Called by [SchemaParser] after construction to wire the mutual dependency.
  void bindParser(SchemaParser parser) {
    _schemaParser = parser;
  }

  /// External pointers in order from the public import to its definition.
  final _imports = <String, List<String>>{};

  /// A component that imports a file gives that target its public name.
  /// Reserve it before traversal so a direct reference encountered earlier
  /// (or a self-reference in the file) uses that same model.
  void registerImports(Map<String, dynamic> schemas) {
    for (final entry in schemas.entries) {
      final raw = entry.value;
      if (raw is! Map) continue;
      final ref = raw[r'$ref'];
      if (ref is! String ||
          ref.startsWith('#') ||
          _schemaParser.extendsRef(raw)) {
        continue;
      }
      var caller = '#/components/schemas/${_encode(entry.key)}';
      var target = location(ref, caller);
      // Stop at an existing binding, including a cycle. Resolution below
      // reports circular aliases and preserves annotations on each hop.
      while (!target.startsWith('#') && !_pointerNames.containsKey(target)) {
        _pointerNames[target] = entry.key;
        (_imports[entry.key] ??= []).add(target);
        final value = valueAt(target, caller);
        if (value is! Map || _schemaParser.extendsRef(value)) break;
        final next = value[r'$ref'];
        if (next is! String) break;
        caller = target;
        target = location(next, caller);
      }
    }
  }

  /// Inheritance-style discriminators are read from the raw component
  /// definitions. Expose the imported definitions and translate their mapping
  /// targets to the names assigned in the entry document.
  Map<String, dynamic> componentDefinitions(Map<String, dynamic> schemas) {
    if (_imports.isEmpty) return schemas;
    final definitions = {...schemas};
    for (final entry in schemas.entries) {
      final imported = _imports[entry.key]?.last;
      final pointer = imported ?? '#/components/schemas/${_encode(entry.key)}';
      final raw = imported == null ? entry.value : valueAt(pointer, pointer);
      if (raw is! Map) continue;
      final discriminator = raw['discriminator'];
      if (discriminator is! Map) continue;

      String mapped(String target) {
        final ref = _mappingReference(target, pointer);
        if (ref == null) return target;
        return _pointerNames[location(ref, pointer)] ?? target;
      }

      definitions[entry.key] = {
        ...raw,
        'discriminator': {
          ...discriminator,
          if (discriminator['mapping'] case final Map mapping)
            'mapping': mapping.map((k, v) => MapEntry(k, mapped(v.toString()))),
          if (discriminator['defaultMapping'] case final String target)
            'defaultMapping': mapped(target),
        },
      };
    }
    return definitions;
  }

  /// Makes later resolutions of the component [name] return [schema], for a
  /// component that was rebuilt after it was first parsed. A reference that
  /// resolves with `inherit: true` still gets the original component.
  void replaceComponent(String name, SchemaObject schema) {
    _replaced['#/components/schemas/${_encode(name)}'] = schema;
    for (final pointer in _imports[name] ?? const <String>[]) {
      _replaced[pointer] = schema;
    }
  }

  /// A property can lead back to a subtype while its base is still being
  /// parsed. The subtype then has a back-reference in its `allOf`, which
  /// cannot contribute any inherited fields. Complete those edges before
  /// promoting discriminated bases, while the original objects are available.
  ///
  /// Follow only inheritance, never properties. Memoize shared ancestors and
  /// keep the sentinel for a cycle made entirely of `allOf` members.
  void completeAllOf(
    Map<String, SchemaObject> components,
    Map<String, SchemaObject> hoisted,
  ) {
    final completed = Map<AllOfSchema, AllOfSchema>.identity();
    final visiting = Set<AllOfSchema>.identity();

    SchemaObject complete(SchemaObject schema) {
      if (schema is! AllOfSchema) return schema;
      if (completed[schema] case final result?) return result;
      visiting.add(schema);
      List<SchemaObject>? updated;
      for (final (i, member) in schema.schemas.indexed) {
        final target = _resolved[cyclicRefPointer(member)] ?? member;
        if (visiting.contains(target)) continue;
        // `nullable` beside the reference belongs to this use of the base.
        final resolved =
            member.isNullable
                ? _schemaParser.asNullable(complete(target))
                : complete(target);
        if (!identical(resolved, member)) {
          (updated ??= [...schema.schemas])[i] = resolved;
        }
      }
      visiting.remove(schema);
      return completed[schema] =
          updated == null
              ? schema
              : AllOfSchema(
                name: schema.name,
                description: schema.description,
                isNullable: schema.isNullable,
                isParameterModel: schema.isParameterModel,
                schemas: updated,
              );
    }

    for (final schemas in [components, hoisted, _pointerSchemas, _resolved]) {
      schemas.updateAll((_, schema) => complete(schema));
    }
  }

  /// The schema a `$ref` to [pointer], which is not a component schema, gave a
  /// name to; a back-reference while it is being resolved, null when there is
  /// none.
  SchemaObject? schemaNamedAt(String pointer) =>
      _resolved[pointer] ??
      (_inProgress.contains(pointer)
          ? createCyclicRef(pointer, targetName: _pointerNames[pointer])
          : null);

  /// Makes a `$ref` to [pointer] return [schema], the inline schema declared
  /// there, now that it has a name.
  void nameSchemaAt(String pointer, SchemaObject schema) {
    _pointerNames[pointer] = schema.name!;
    _resolved[pointer] = schema;
  }

  static String _encode(String segment) =>
      segment.replaceAll('~', '~0').replaceAll('/', '~1');

  /// Resolves [ref] (a `$ref` value, e.g., `'#/components/schemas/User'`) to
  /// a [SchemaObject].
  ///
  /// Throws [OpenApiParseException] if:
  ///   - [ref] is not a local file or JSON Pointer
  ///   - The pointed-to location does not exist in the document
  ///
  /// With [inherit] the original component is returned even when it was
  /// replaced: an `allOf` member contributes the members the schema declares,
  /// not the union a discriminated base was turned into.
  SchemaObject resolve(
    String ref,
    String callerPointer, {
    bool inherit = false,
  }) =>
      _resolveAt(location(ref, callerPointer), callerPointer, inherit: inherit);

  SchemaObject _resolveAt(
    String pointer,
    String callerPointer, {
    bool inherit = false,
  }) {
    if (!inherit && _replaced.containsKey(pointer)) {
      return _replaced[pointer]!;
    }

    // Memoization: already resolved → return cached result
    if (_resolved.containsKey(pointer)) {
      return _resolved[pointer]!;
    }

    // Cycle detection: currently being resolved → return sentinel
    if (_inProgress.contains(pointer)) {
      return createCyclicRef(pointer, targetName: _pointerNames[pointer]);
    }

    _inProgress.add(pointer);
    try {
      final value = valueAt(pointer, callerPointer);
      final rawSchema =
          value is bool
              ? _schemaParser.schemaMap(value, callerPointer)
              : objectAt(pointer, callerPointer);
      final hash = pointer.indexOf('#');
      final segments = pointer.substring(hash + 1).split('/');
      // A component schema keeps its key as its name, e.g.
      // '/components/schemas/User' → 'User'. Any other target gets a name
      // derived from its pointer.
      final isComponent = hash == 0 && _isComponentSchema(segments);
      final componentName =
          isComponent
              ? _unescape(segments.last)
              : _pointerNames[pointer] ??= _schemaParser.allocateClassName(
                segments.length == 1
                    ? p.basenameWithoutExtension(
                      Uri.parse(pointer.substring(0, hash)).toFilePath(),
                    )
                    : _nameFromPointer(segments),
              );

      final schema = _schemaParser.parseWithName(
        rawSchema,
        pointer,
        componentName,
      );
      if (rawSchema[r'$ref'] is String && isCyclicRef(schema)) {
        // Only a return to this exact pointer is an alias loop. A recursive
        // property can reach an in-progress object through a different alias
        // with the same public name. Never cache that temporary back-reference.
        if (cyclicRefPointer(schema) == pointer) {
          throw OpenApiParseException(
            'Circular \$ref chain while resolving schema "$pointer".',
            jsonPointer: pointer,
            sourceSpan: _sourceMap.spanAt(pointer),
          );
        }
        return schema;
      }
      _resolved[pointer] = schema;
      if (!isComponent) {
        _pointerSchemas[componentName] = schema;
        if (deprecationOf(rawSchema, pointer) case final deprecation?) {
          _pointerDeprecations[componentName] = deprecation.description;
        }
      }
      return schema;
    } finally {
      _inProgress.remove(pointer);
    }
  }

  /// A bare discriminator name belongs to the document declaring the
  /// discriminator. Leave entry names intact, but qualify imported names so
  /// both unions and inheritance can look up their assigned component names.
  String? _mappingReference(String value, String caller) {
    if (value.contains('#') || value.contains('/')) return value;
    final file = documents?.resolveFile('', caller) ?? '';
    final document = file.isEmpty ? _document : documents!.load(file);
    final components = document['components'];
    final schemas = components is Map ? components['schemas'] : null;
    if (schemas is Map && schemas.containsKey(value)) {
      if (file.isEmpty) return null;
      return '#/components/schemas/${Uri.encodeComponent(_encode(value))}';
    }
    const extensions = {'.yaml', '.yml', '.json'};
    return documents != null &&
            extensions.contains(p.extension(value).toLowerCase())
        ? value
        : null;
  }

  /// The location used to resolve a discriminator mapping to a schema name,
  /// or null when the caller uses the mapping text directly.
  String? pointerTargetLocation(String value, String callerPointer) {
    final ref = _mappingReference(value, callerPointer);
    if (ref == null) return null;
    final pointer = location(ref, callerPointer);
    if (pointer.startsWith('#/') && _isComponentSchema(pointer.split('/'))) {
      return null;
    }
    return pointer;
  }

  /// The reference's identity for schema comparisons. Keep unresolved text
  /// separate so schema parsing can report malformed references.
  (String?, String?) referenceForComparison(String ref, String pointer) {
    try {
      return (location(ref, pointer), null);
    } on OpenApiParseException {
      return (null, ref);
    }
  }

  /// The discriminator with references represented by their target identities.
  Map<Object?, Object?> discriminatorForComparison(
    Map<Object?, Object?> discriminator,
    String pointer,
  ) => {
    ...discriminator,
    if (discriminator['mapping'] case final Map mapping)
      'mapping': {
        for (final MapEntry(:key, :value) in mapping.entries)
          key: _mappingTargetForComparison(
            value,
            '$pointer/mapping/${_encode('$key')}',
          ),
      },
    if (discriminator['defaultMapping'] case final String target)
      // A fragment-only default always resolves, including entry components.
      'defaultMapping':
          target.startsWith('#')
              ? referenceForComparison(target, '$pointer/defaultMapping')
              : _mappingTargetForComparison(target, '$pointer/defaultMapping'),
  };

  /// Keeps names and malformed values as written until schema parsing.
  Object? _mappingTargetForComparison(Object? value, String pointer) {
    try {
      final target = pointerTargetLocation(value.toString(), pointer);
      return target == null ? value : (target, null);
    } on OpenApiParseException {
      return value;
    }
  }

  String? pointerTargetName(String value, String callerPointer) {
    final pointer = pointerTargetLocation(value, callerPointer);
    if (pointer == null) return null;
    final target = _resolveAt(pointer, callerPointer);
    return isCyclicRef(target) ? cyclicRefTargetName(target) : target.name;
  }

  static bool _isComponentSchema(List<String> segments) =>
      segments.length == 4 &&
      segments[1] == 'components' &&
      segments[2] == 'schemas';

  static String _unescape(String segment) =>
      segment.replaceAll('~1', '/').replaceAll('~0', '~');

  /// The name base of the schema at [segments] (a pointer split on `/`): its
  /// path, without the `components/schemas` prefix nor the keywords that only
  /// hold schemas (`$defs`, `properties`, ...), e.g. `Order` + `Address` for
  /// `/components/schemas/Order/$defs/Address`.
  static String _nameFromPointer(List<String> segments) {
    const containers = {
      r'$defs',
      'definitions',
      'properties',
      'components',
      'schemas',
    };
    final parts = [
      for (final segment in segments.skip(1))
        if (!containers.contains(segment)) _unescape(segment),
    ];
    return parts.map(toPascalCase).join();
  }

  /// Resolves [ref] to the raw (unparsed) object it points at, for Reference
  /// Objects that are not schemas — e.g. `#/components/parameters/TenantId`.
  ///
  /// Throws [OpenApiParseException] if [ref] is not a local reference
  /// or its target does not exist or is not a map. The error points at
  /// [callerPointer], the location of the Reference Object.
  Map<String, dynamic> resolveObject(String ref, String callerPointer) {
    return objectAt(location(ref, callerPointer), callerPointer);
  }

  /// Whether the raw schema [raw], or the component it `$ref`s (followed
  /// through a chain of references), declares [flag] (`readOnly`/`writeOnly`)
  /// as `true`. The members of an `allOf` wrapper are inspected too, however
  /// they are reached. An unresolvable reference counts as not declaring it:
  /// the parse of the schema itself reports it.
  bool declaresFlag(Map raw, String flag, String caller) =>
      _declaresFlag(raw, flag, caller, <String>{});

  bool _declaresFlag(Map raw, String flag, String caller, Set<String> seen) {
    if (raw[flag] == true) return true;
    final ref = raw[r'$ref'];
    if (ref is String) {
      try {
        final pointer = location(ref, caller);
        if (seen.add(pointer) &&
            _declaresFlag(
              objectAt(pointer, caller, booleans: true),
              flag,
              pointer,
              seen,
            )) {
          return true;
        }
      } on OpenApiParseException {
        // Reported by the parse of the schema itself.
        return false;
      }
      // Where the parser ignores the `allOf` beside a reference (3.0), it
      // must not add a flag either.
      if (!_schemaParser.extendsRef(raw)) return false;
    }
    final allOf = raw['allOf'];
    if (allOf is List) {
      for (final member in allOf) {
        if (member is Map && _declaresFlag(member, flag, caller, seen)) {
          return true;
        }
      }
    }
    return false;
  }

  /// The `default` of the raw schema [raw]: its own, else the one of the
  /// component its `$ref` chain leads to, else of a member of its `allOf`.
  /// The nearest one wins, and an explicit `null` is no default.
  ({Object? value})? defaultOf(Map raw, String caller) =>
      _defaultOf(raw, caller, <String>{});

  ({Object? value})? _defaultOf(Map raw, String caller, Set<String> seen) {
    if (raw.containsKey('default')) return (value: raw['default']);
    final ref = raw[r'$ref'];
    if (ref is String) {
      try {
        final pointer = location(ref, caller);
        if (seen.add(pointer)) {
          final found = _defaultOf(
            objectAt(pointer, caller, booleans: true),
            pointer,
            seen,
          );
          if (found != null) return found;
        }
      } on OpenApiParseException {
        // Reported by the parse of the schema itself.
        return null;
      }
      if (!_schemaParser.extendsRef(raw)) return null;
    }
    if (raw['allOf'] case final List allOf) {
      for (final member in allOf.whereType<Map>()) {
        if (_defaultOf(member, caller, seen) case final found?) return found;
      }
    }
    return null;
  }

  /// The `description` of the first deprecated schema among [raw], what it
  /// `$ref`s and the members of its `allOf`; null when none says why. The
  /// description of a schema that is not deprecated is no reason. With
  /// [throughAllOf] false, what an `allOf` extends is left out.
  String? deprecationReason(
    Map raw,
    String caller, {
    bool throughAllOf = true,
  }) {
    final seen = <String>{};
    String? reasonOf(Map raw, String caller) {
      if (raw['deprecated'] == true) {
        if (raw['description'] case final String text) return text;
      }
      final ref = raw[r'$ref'];
      if (ref is String) {
        try {
          final pointer = location(ref, caller);
          if (seen.add(pointer)) {
            final reason = reasonOf(
              objectAt(pointer, caller, booleans: true),
              pointer,
            );
            if (reason != null) return reason;
          }
        } on OpenApiParseException {
          // Reported by the parse of the schema itself.
          return null;
        }
        if (!_schemaParser.extendsRef(raw)) return null;
      }
      if (throughAllOf) {
        if (raw['allOf'] case final List allOf) {
          for (final member in allOf.whereType<Map>()) {
            if (reasonOf(member, caller) case final reason?) return reason;
          }
        }
      }
      return null;
    }

    return reasonOf(raw, caller);
  }

  /// The component [raw] declared `deprecated`, by itself or by a schema it
  /// is a `\$ref` alias of, with its `description`, else the one of the
  /// deprecated schema; null when it is not. What an `allOf` extends does not
  /// deprecate it.
  ({String? description})? deprecationOf(Map raw, String caller) {
    var schema = raw;
    var pointer = caller;
    var deprecated = false;
    final seen = <String>{};
    while (true) {
      deprecated |= schema['deprecated'] == true;
      final ref = schema[r'$ref'];
      // What extends a schema is not an alias of it.
      if (ref is! String || _schemaParser.extendsRef(schema)) break;
      final target = location(ref, pointer);
      if (!seen.add(target)) break;
      final next = valueAt(target, pointer);
      if (next is! Map) break;
      schema = next;
      pointer = target;
    }
    if (!deprecated) return null;
    final own = raw['description'];
    return (
      description:
          own is String
              ? own
              : deprecationReason(raw, caller, throughAllOf: false),
    );
  }

  static final _remote = RegExp(r'^(https?:|//)', caseSensitive: false);

  /// The identity used for caches, cycle detection and source locations.
  String location(String ref, String callerPointer) {
    final hash = ref.indexOf('#');
    final path = hash < 0 ? ref : ref.substring(0, hash);
    final fragment = hash < 0 ? '#' : canonical(ref.substring(hash));
    Never fail(String reason) =>
        throw OpenApiParseException(
          'Invalid \$ref "$ref". $reason',
          jsonPointer: callerPointer,
          sourceSpan: _sourceMap.spanAt(callerPointer),
        );
    if (path.isNotEmpty && _remote.hasMatch(path)) {
      fail('Remote references are not supported. Use a local file.');
    }
    if (path.isNotEmpty && documents == null) {
      fail('Resolving a local file requires an input spec path.');
    }
    if (fragment != '#' && !fragment.startsWith('#/')) {
      fail('Expected a JSON Pointer fragment starting with "#/".');
    }
    try {
      final file = documents?.resolveFile(path, callerPointer) ?? '';
      if (file.isEmpty && fragment == '#') fail('Expected a JSON Pointer.');
      return '$file$fragment';
    } on FormatException catch (error) {
      fail(error.message);
    } on ArgumentError catch (error) {
      fail(error.toString());
    } on UnsupportedError catch (error) {
      fail(error.toString());
    }
  }

  /// Whether the schema [raw], itself or through its `$ref`s, is the boolean
  /// `false`, which no value matches.
  bool isNever(Object? raw, String callerPointer) {
    var value = raw;
    var pointer = callerPointer;
    final seen = <String>{};
    while (value is Map && value[r'$ref'] is String) {
      // What is beside the reference can only narrow it further.
      final target = location(value[r'$ref'] as String, pointer);
      if (!seen.add(target)) return false;
      value = valueAt(target, pointer);
      pointer = target;
    }
    return value == false;
  }

  /// With [booleans], a boolean schema is read too: `true` as `{}`, `false` as
  /// a schema that matches nothing.
  Map<String, dynamic> objectAt(
    String pointer,
    String callerPointer, {
    bool booleans = false,
  }) {
    final current = valueAt(pointer, callerPointer);
    if (booleans && current is bool) {
      return {if (!current) 'not': <String, dynamic>{}};
    }
    if (current is! Map) {
      throw OpenApiParseException(
        '\$ref target "$pointer" must be an object (map), '
        'but found ${current.runtimeType}.',
        jsonPointer: callerPointer,
        sourceSpan: _sourceMap.spanAt(callerPointer),
      );
    }
    if (!pointer.startsWith('#')) documents!.targets.add(current);
    return Map<String, dynamic>.from(current);
  }

  /// The value at [pointer], of any type.
  Object? valueAt(String pointer, String callerPointer) {
    final hash = pointer.indexOf('#');
    final file = pointer.substring(0, hash);
    final segments = pointer.substring(hash + 1).split('/').skip(1);
    dynamic current;
    try {
      current = file.isEmpty ? _document : documents!.load(file);
    } on FormatException catch (error) {
      throw OpenApiParseException(
        'Cannot resolve \$ref "$pointer". ${error.message}',
        jsonPointer: callerPointer,
        sourceSpan: _sourceMap.spanAt(callerPointer),
      );
    }
    var currentPointer = '$file#';

    for (final segment in segments) {
      // RFC 6901: unescape '~1' → '/', '~0' → '~'
      final unescaped = segment.replaceAll('~1', '/').replaceAll('~0', '~');
      currentPointer = '$currentPointer/$segment';

      if (current is List) {
        // RFC 6901: an array segment is a decimal index without leading zeros.
        // tryParse: an index too large for an int is out of range too.
        final index =
            RegExp(r'^(0|[1-9][0-9]*)$').hasMatch(unescaped)
                ? int.tryParse(unescaped)
                : null;
        if (index == null || index >= current.length) {
          throw OpenApiParseException(
            '\$ref target not found: "$pointer". '
            '"$currentPointer" is not a valid index of the array '
            '(${current.length} items).',
            jsonPointer: callerPointer,
            sourceSpan: _sourceMap.spanAt(callerPointer),
          );
        }
        current = current[index];
        continue;
      }
      if (current is! Map) {
        throw OpenApiParseException(
          'Cannot navigate to "$pointer": '
          '"$currentPointer" is not a map or an array '
          '(found ${current.runtimeType}).',
          jsonPointer: callerPointer,
          sourceSpan: _sourceMap.spanAt(callerPointer),
        );
      }
      if (!current.containsKey(unescaped)) {
        throw OpenApiParseException(
          '\$ref target not found: "$pointer". '
          'The path "$currentPointer" does not exist in this document.',
          jsonPointer: callerPointer,
          sourceSpan: _sourceMap.spanAt(callerPointer),
        );
      }
      current = current[unescaped];
    }

    return current;
  }
}

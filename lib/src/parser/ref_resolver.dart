import '../model/openapi_parse_exception.dart';
import '../model/schema_object.dart';
import '../name_registry/name_converter.dart';
import 'schema_parser.dart';
import 'source_map.dart';

/// Resolves same-file `$ref` pointers in an OpenAPI document.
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

  RefResolver(this._document, this._sourceMap);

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

  /// Called by [SchemaParser] after construction to wire the mutual dependency.
  void bindParser(SchemaParser parser) {
    _schemaParser = parser;
  }

  /// Makes later resolutions of the component [name] return [schema], for a
  /// component that was rebuilt after it was first parsed. A reference that
  /// resolves with `inherit: true` still gets the original component.
  void replaceComponent(String name, SchemaObject schema) {
    _replaced['/components/schemas/${_encode(name)}'] = schema;
  }

  static String _encode(String segment) =>
      segment.replaceAll('~', '~0').replaceAll('/', '~1');

  /// Resolves [ref] (a `$ref` value, e.g., `'#/components/schemas/User'`) to
  /// a [SchemaObject].
  ///
  /// Throws [OpenApiParseException] if:
  ///   - [ref] does not start with `'#/'` (external refs are unsupported in v0.1.0)
  ///   - The pointed-to location does not exist in the document
  ///
  /// With [inherit] the original component is returned even when it was
  /// replaced: an `allOf` member contributes the members the schema declares,
  /// not the union a discriminated base was turned into.
  SchemaObject resolve(
    String ref,
    String callerPointer, {
    bool inherit = false,
  }) {
    _requireSameDocument(ref, callerPointer);

    // Convert '#/components/schemas/Foo' → '/components/schemas/Foo'
    final pointer = canonical(ref).substring(1);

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
      final rawSchema = _navigateTo(pointer, callerPointer);
      final segments = pointer.split('/');
      // A component schema keeps its key as its name, e.g.
      // '/components/schemas/User' → 'User'. Any other target gets a name
      // derived from its pointer.
      final isComponent = _isComponentSchema(segments);
      final componentName =
          isComponent
              ? _unescape(segments.last)
              : (_pointerNames[pointer] = _schemaParser.allocateClassName(
                _nameFromPointer(segments),
              ));

      final schema = _schemaParser.parseWithName(
        rawSchema,
        pointer,
        componentName,
      );
      _resolved[pointer] = schema;
      if (!isComponent) _pointerSchemas[componentName] = schema;
      return schema;
    } finally {
      _inProgress.remove(pointer);
    }
  }

  /// The spec name of the schema [ref] points at when it is not a component
  /// schema (`#/components/schemas/Order/$defs/Cat` → `OrderCat`), resolving it
  /// if nothing referenced it yet; null for a component reference or a value
  /// that is not a pointer (a bare schema name).
  String? pointerTargetName(String ref, String callerPointer) {
    if (!ref.startsWith('#/')) return null;
    final segments = canonical(ref).substring(1).split('/');
    if (_isComponentSchema(segments)) return null;
    final target = resolve(ref, callerPointer);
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
  /// Throws [OpenApiParseException] if [ref] is not a same-document reference
  /// or its target does not exist or is not a map. The error points at
  /// [callerPointer], the location of the Reference Object.
  Map<String, dynamic> resolveObject(String ref, String callerPointer) {
    _requireSameDocument(ref, callerPointer);
    return _navigateTo(canonical(ref).substring(1), callerPointer);
  }

  /// Whether the raw schema [raw], or the component it `$ref`s (followed
  /// through a chain of references), declares [flag] (`readOnly`/`writeOnly`)
  /// as `true`. The members of an `allOf` wrapper are inspected too, however
  /// they are reached. An unresolvable reference counts as not declaring it:
  /// the parse of the schema itself reports it.
  bool declaresFlag(Map raw, String flag) =>
      _declaresFlag(raw, flag, <String>{});

  bool _declaresFlag(Map raw, String flag, Set<String> seen) {
    if (raw[flag] == true) return true;
    final ref = raw[r'$ref'];
    if (ref is String) {
      // Schema parsing follows the reference and ignores its `allOf`
      // siblings, so they must not add a flag either.
      if (!ref.startsWith('#/') || !seen.add(ref)) return false;
      try {
        final target = _navigateTo(canonical(ref).substring(1), '#');
        return _declaresFlag(target, flag, seen);
      } on OpenApiParseException {
        // Reported by the parse of the schema itself.
        return false;
      }
    }
    final allOf = raw['allOf'];
    if (allOf is List) {
      for (final member in allOf) {
        if (member is Map && _declaresFlag(member, flag, seen)) return true;
      }
    }
    return false;
  }

  void _requireSameDocument(String ref, String callerPointer) {
    if (!ref.startsWith('#/')) {
      throw OpenApiParseException(
        'External \$ref is not supported in v0.1.0 (planned for v0.2.x): "$ref". '
        'Only same-document references starting with "#/" are supported.',
        jsonPointer: callerPointer,
        sourceSpan: _sourceMap.spanAt(callerPointer),
      );
    }
  }

  /// Navigates to [pointer] (e.g., `'/components/schemas/User'`) within [_document].
  ///
  /// Throws [OpenApiParseException] if any segment along the path is missing.
  Map<String, dynamic> _navigateTo(String pointer, String callerPointer) {
    // [pointer] is already canonical (see [canonical]).
    // pointer starts with '/', split skips the empty leading segment
    final segments = pointer.split('/').skip(1).toList();
    dynamic current = _document;
    var currentPointer = '#';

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
            '\$ref target not found: "#$pointer". '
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
          'Cannot navigate to "#$pointer": '
          '"$currentPointer" is not a map or an array '
          '(found ${current.runtimeType}).',
          jsonPointer: callerPointer,
          sourceSpan: _sourceMap.spanAt(callerPointer),
        );
      }
      if (!current.containsKey(unescaped)) {
        throw OpenApiParseException(
          '\$ref target not found: "#$pointer". '
          'The path "$currentPointer" does not exist in this document.',
          jsonPointer: callerPointer,
          sourceSpan: _sourceMap.spanAt(callerPointer),
        );
      }
      current = current[unescaped];
    }

    if (current is! Map) {
      throw OpenApiParseException(
        '\$ref target "#$pointer" must be an object (map), '
        'but found ${current.runtimeType}.',
        jsonPointer: callerPointer,
        sourceSpan: _sourceMap.spanAt(callerPointer),
      );
    }
    return Map<String, dynamic>.from(current);
  }
}

import '../model/media_type.dart';
import '../model/openapi_parse_exception.dart';
import '../model/schema_object.dart';
import '../model/spec_document.dart';
import '../name_registry/name_converter.dart';
import 'operation_naming.dart';
import 'ref_resolver.dart';
import 'schema_parser.dart';
import 'server_parser.dart';
import 'source_map.dart';

/// Standard HTTP methods defined in OpenAPI 3.0/3.1/3.2 PathItem.
const _kStandardMethods = {
  'get',
  'post',
  'put',
  'patch',
  'delete',
  'head',
  'options',
  'trace',
};

/// Methods whose request body is never sent: they get no alternative bodies.
const _kBodylessMethods = {'get', 'head', 'options'};

/// The fields of a server-sent event: an item schema with only these describes
/// the event, any other one its `data`.
const _kEventFields = {'data', 'event', 'id', 'retry'};

/// A schema of the `data` of an event; [isJson] when it is the one of the JSON
/// value the text holds. [orNull] is the schema around it, if that one adds
/// `null`.
typedef _EventData =
    ({
      Map<String, dynamic> schema,
      String pointer,
      bool isJson,
      (Map<String, dynamic>, String)? orNull,
    });

/// The names an event can have (null for any) and its `data`, if declared.
typedef _EventVariant = ({Set<String>? names, _EventData? data});

/// A traversal can be reused when the same references would close cycles.
/// [cuts] were already on the path on entry, [expanded] were visited below it.
typedef _EventTraversal =
    ({Set<_EventVariant> variants, Set<String> cuts, Set<String> expanded});

typedef _Parameters = Map<(String, String), ParameterObject Function()>;

/// Parses the `paths` object from a raw spec map into a list of [OperationItem]s.
///
/// Handles:
///   - All standard HTTP methods (GET/POST/PUT/PATCH/DELETE/HEAD/OPTIONS/TRACE)
///   - OpenAPI 3.2 QUERY and the methods declared in `additionalOperations`
///   - `in: querystring` parameter location (PARSE-08)
///   - Inline request body and response schemas (named via operationId or path)
///
/// One instance per parse invocation.
final class OperationParser {
  final SourceMap _sourceMap;
  final SchemaParser _schemaParser;
  final RefResolver _refResolver;

  /// The names of the component schemas: a model of a further media type
  /// never takes one of them.
  final Set<String> _componentNames;

  const OperationParser(
    this._sourceMap,
    this._schemaParser,
    this._refResolver, {
    Set<String> componentNames = const {},
  }) : _componentNames = componentNames;

  /// The names the models of inline request and response schemas of [paths]
  /// may get (`<Base>Request`, `<Base>Response`), read from the raw document
  /// before anything is parsed, so that nothing else is given one of them.
  ///
  /// Errors are left to [parseOperations], which reports them.
  Set<String> inlineModelNames(Map<String, dynamic> paths, String specVersion) {
    final (:primary, :variants, responses: _) = _scanInlineNames(
      paths,
      specVersion,
    );
    return {...primary, ...variants};
  }

  /// The inline model names of [paths], split into those of the primary
  /// request bodies and responses, and those of the request bodies of the
  /// further media types, which are numbered around the first ones.
  ///
  /// [responses] maps each operation base and natural response suffix to
  /// its numbered replacement when the class name was already taken.
  ({
    Set<String> primary,
    Set<String> variants,
    Map<(String, String), String> responses,
  })
  _scanInlineNames(Map<String, dynamic> paths, String specVersion) {
    final names = <String>{};
    final variantNames = <String>{};
    final pending = <(String, Map, String)>[];
    final pendingResponses = <(String, String)>{};
    final responsePrefixes = <String>{};
    final pendingCreated = <(String, String)>{};
    final responseNames = <(String, String), String>{};

    try {
      final baseNames = _allocateBaseNames(paths, specVersion);
      paths.forEach((pathKey, pathItemRaw) {
        if (pathItemRaw is! Map) return;
        final (pathItem, sources) = _resolvePathItem(
          Map<String, dynamic>.from(pathItemRaw),
          '#/paths/${_encodePointerSegment(pathKey.toString())}',
        );
        for (final (method, op, pointer) in _pathOperations(
          pathItem,
          sources,
          specVersion,
        )) {
          final base = baseNames[(pathKey.toString(), pointer)]!;
          if (base.isEmpty) continue;
          if (op['requestBody'] case final Map body) {
            final (resolved, source) = _followRefs(
              Map<String, dynamic>.from(body),
              '$pointer/requestBody',
              'request body',
            );
            if (_isInline(resolved['content'])) names.add('${base}Request');
            if (!_kBodylessMethods.contains(method) &&
                resolved['content'] is Map) {
              pending.add((base, resolved['content'] as Map, source));
            }
          }
          if (op['responses'] case final Map responses) {
            // Each response with the pointer it was read from: a `$ref` in its
            // schema resolves against the document that owns it.
            final resolved = {
              for (final MapEntry(:key, :value) in responses.entries)
                if (value is Map)
                  key.toString(): _followRefs(
                    Map<String, dynamic>.from(value),
                    '$pointer/responses/$key',
                    'response',
                  ),
            };
            for (final MapEntry(key: code, value: (response, source))
                in resolved.entries) {
              if (_isInline(response['content'])) {
                final suffix = _ownModelSuffix(
                  code,
                  response,
                  source,
                  resolved['200'],
                );
                if (suffix != null) {
                  pendingCreated.add((base, suffix));
                } else if (_mayNameModel(
                  _rawSchema(response, source).$1,
                  includeItems: false,
                )) {
                  pendingResponses.add((base, responseSuffix(code)));
                } else {
                  // Arrays use the response name only as a prefix. A component
                  // named RowsResponse leaves RowsResponseItem free.
                  responsePrefixes.add('$base${responseSuffix(code)}');
                }
              }
            }
          }
        }
      });
      final classes = {
        for (final name in {...names, ..._componentNames})
          toClassIdentifier(name),
      };
      // A matching 200 and 201 share one slot. Give the usual names
      // priority over the extra model of a distinct 201.
      for (final (base, own) in [...pendingResponses, ...pendingCreated]) {
        var suffix = own;
        var n = 1;
        while (!classes.add(toClassIdentifier('$base$suffix'))) {
          n++;
          suffix = '${own}_${n}_';
        }
        if (suffix != own) responseNames[(base, own)] = suffix;
        names.add('$base$suffix');
      }
      names.addAll(responsePrefixes);
      // The further media types come after every primary name, in the order
      // the operations are parsed: the same suffixes are handed out there.
      final taken = {...names, ..._componentNames};
      for (final (base, content, source) in pending) {
        final mediaTypes = content.keys.map((k) => k.toString()).toList();
        final suffixes = _allocateSuffixes(
          base,
          requestMediaTypeSuffixes(mediaTypes, selectMediaType(mediaTypes)),
          taken,
        );
        for (final MapEntry(:key, :value) in suffixes.entries) {
          // A multipart body gets a model of its own even when it is a `$ref`.
          if (_isTypedRequestMedia(content, key, source) &&
              (_isInline(content, key) ||
                  classifyMediaType(key) == MediaTypeKind.multipart)) {
            variantNames.add('$base${value}Request');
          }
        }
      }
    } on OpenApiParseException {
      // Reported by parseOperations.
    }
    return (primary: names, variants: variantNames, responses: responseNames);
  }

  /// Whether the media type of [content] that would be typed carries an
  /// inline schema (anything but a `$ref`).
  bool _isInline(Object? content, [String? mediaType]) {
    if (content is! Map) return false;
    mediaType ??= selectMediaType(content.keys.map((k) => k.toString()));
    final media = mediaType == null ? null : content[mediaType];
    final schema = media is Map ? media['schema'] : null;
    return schema is Map && schema.isNotEmpty && !_isReference(schema);
  }

  /// Whether [schema] stands for another schema: a `$ref` with nothing beside
  /// it that adds to it.
  bool _isReference(Map schema) =>
      schema.containsKey(r'$ref') && !_schemaParser.extendsRef(schema);

  /// Whether the generator types the request body of [mediaType], a key of
  /// [content], which belongs to the object at [pointer].
  ///
  /// Only the kinds it types need a schema; the one of any other media type
  /// (XML, binary, ...) never reaches the generated code. Beside a JSON body,
  /// a range stays untyped: it would be the same method twice.
  bool _isTypedRequestMedia(Map content, String mediaType, String pointer) {
    if (isJsonRange(mediaType)) {
      final primary =
          selectMediaType(content.keys.map((k) => k.toString())) ?? mediaType;
      return (mediaType == primary ||
              !_isJsonContent(content, primary, pointer)) &&
          _isJsonContent(content, mediaType, pointer);
    }
    return switch (classifyMediaType(mediaType)) {
      MediaTypeKind.json ||
      MediaTypeKind.formUrlEncoded ||
      MediaTypeKind.multipart => true,
      _ => false,
    };
  }

  /// Whether the body of [mediaType], a key of [content], which belongs to the
  /// object at [pointer], is JSON: a JSON media type, or a range that includes
  /// JSON (`*/*`, `application/*`) with a schema that is not binary.
  bool _isJsonContent(Map content, String mediaType, String pointer) {
    if (classifyMediaType(mediaType) == MediaTypeKind.json) return true;
    if (!isJsonRange(mediaType)) return false;
    final media = content[mediaType];
    var schema = media is Map ? media['schema'] : null;
    if (schema == true) schema = const <String, Object>{};
    return schema is Map &&
        !_isRawBinary(
          Map<String, dynamic>.from(schema),
          '$pointer/content/${_encodePointerSegment(mediaType)}/schema',
          {},
        );
  }

  /// [isBinarySchema] of a schema that is not parsed yet, through its `$ref`s,
  /// a lone `allOf` member and a member beside `null`.
  bool _isRawBinary(
    Map<String, dynamic> raw,
    String pointer,
    Set<String> visited,
  ) {
    final (schema, source) = _followRefs(raw, pointer, 'schema');
    if (!visited.add(source)) return false;
    for (final key in const ['allOf', 'anyOf', 'oneOf']) {
      if (schema[key] case final List members) {
        final values = [
          for (final (index, member) in members.indexed)
            // `allOf` takes no notice of `true`.
            if (_branch(member, '$source/$key/$index') case final branch?
                when key != 'allOf' || member != true)
              (index, branch),
        ];
        if (values case [(final index, final member)]) {
          return _isRawBinary(
            Map<String, dynamic>.from(member),
            '$source/$key/$index',
            visited,
          );
        }
      }
    }
    final type = schema['type'];
    final types = [
      for (final t in type is List ? type : [type])
        if (t != null && t != 'null') t,
    ];
    if (types.contains('array')) {
      final items = schema['items'];
      return items is Map &&
          _isRawBinary(
            Map<String, dynamic>.from(items),
            '$source/items',
            visited,
          );
    }
    // Without a `type`, the keywords of binary content still say what it is.
    return (types.isEmpty || types.length == 1 && types.single == 'string') &&
        PrimitiveSchema(
          primitiveType: 'string',
          format: schema['format'] as String?,
          contentMediaType: schema['contentMediaType'] as String?,
          contentEncoding: schema['contentEncoding'] as String?,
        ).isBinary;
  }

  /// The union branch [member], at [pointer], as a schema object, `true` being
  /// `{}`; null when it is `false` or only `null`.
  Map? _branch(Object? member, String pointer) => switch (member) {
    true => const <String, Object>{},
    Map()
        when !_refResolver.isNever(member, pointer) &&
            !_isRawNull(member, pointer) =>
      member,
    _ => null,
  };

  /// Whether [raw], at [pointer], is a `{type: 'null'}` or a `$ref` to one.
  bool _isRawNull(Map raw, String pointer) {
    final (schema, _) = _followRefs(
      Map<String, dynamic>.from(raw),
      pointer,
      'schema',
    );
    return schema['type'] == 'null';
  }

  /// [suffixes] with the ones whose `<base><suffix>Request` model name is in
  /// [taken] numbered (`Form` → `Form_2_`); the names given out are added to
  /// [taken].
  Map<String, String> _allocateSuffixes(
    String base,
    Map<String, String> suffixes,
    Set<String> taken,
  ) {
    final result = <String, String>{};
    for (final MapEntry(:key, :value) in suffixes.entries) {
      var suffix = value;
      var n = 1;
      while (!taken.add('$base${suffix}Request')) {
        n++;
        suffix = '${value}_${n}_';
      }
      result[key] = suffix;
    }
    return result;
  }

  /// Parses [paths] map (raw `paths:` object) into [OperationItem] list.
  ///
  /// [specVersion] controls version-specific behaviour (e.g., 3.2 features).
  List<OperationItem> parseOperations(
    Map<String, dynamic> paths,
    String specVersion, {
    List<SecurityRequirement> documentSecurity = const [],
  }) {
    // Allocate parameter models last so they cannot take names from schemas
    // resolved by later operations.
    final operations = <OperationItem Function()>[];
    final baseNames = _allocateBaseNames(paths, specVersion);
    // Model names of the primary bodies and responses of every operation,
    // and then of the further media types as they are handed out: a model of
    // one request body never takes the name of another.
    final scanned = _scanInlineNames(paths, specVersion);
    final modelNames = {...scanned.primary, ..._componentNames};
    final takenBases = {for (final n in baseNames.values) toPascalCase(n)};
    final streamOwners = <String>{};

    paths.forEach((pathKey, pathItemRaw) {
      if (pathItemRaw is! Map) return;
      final (pathItem, sources) = _resolvePathItem(
        Map<String, dynamic>.from(pathItemRaw),
        '#/paths/${_encodePointerSegment(pathKey.toString())}',
      );

      // Path-level parameters (merged into each operation, overridden by op-level)
      final pathLevelParams = _parseParameters(
        pathItem['parameters'] as List? ?? [],
        sources['parameters'] ?? '',
        operationBaseName(null, '', pathKey.toString()),
      );

      final pathServers = parseServers(pathItem['servers']);
      for (final (method, raw, opPointer) in _pathOperations(
        pathItem,
        sources,
        specVersion,
      )) {
        final operation = Map<String, dynamic>.from(raw);
        operations.add(
          _parseOperation(
            operation,
            method,
            pathKey.toString(),
            opPointer,
            pathLevelParams,
            pathServers,
            documentSecurity,
            baseNames[(pathKey.toString(), opPointer)]!,
            modelNames,
            scanned.responses,
            takenBases: takenBases,
            streamOwners: streamOwners,
            withAlternatives: !_kBodylessMethods.contains(method),
          ),
        );
      }
    });

    return [for (final build in operations) build()];
  }

  /// Parses the operations of [webhooks] and of the `callbacks` of every
  /// operation, those of [paths] and nested ones included.
  ///
  /// The API sends these requests, so they have no method: only the request
  /// bodies and responses are read, for their models. These are named after
  /// the webhook or callback, followed by the method when its Path Item has
  /// several. A callback shared by several operations is parsed once.
  ///
  /// Call it after [parseOperations]: a name that a schema or one of
  /// [baseNames] (those of [paths]) already has is numbered, so a webhook
  /// never renames another model. [unionBranchNames] gives the names the
  /// branches of the unions parsed so far will get; it is only called when
  /// there is a model to name.
  List<OperationItem> parseReceivedOperations(
    Map<String, dynamic> paths,
    Object? webhooks,
    String specVersion,
    Set<String> baseNames,
    Iterable<String> Function() unionBranchNames,
  ) {
    // Path Items with their pointer and the name of what declares them.
    final items = <(String, Map, String)>[];

    void addCallbacks(Map operation, String pointer) {
      if (operation['callbacks'] case final Map callbacks) {
        for (final MapEntry(:key, :value) in callbacks.entries) {
          if (value is! Map) continue;
          final (callback, source) = _followRefs(
            Map<String, dynamic>.from(value),
            '$pointer/callbacks/${_encodePointerSegment(key.toString())}',
            'callback',
          );
          final name = toPascalCase(key.toString());
          for (final MapEntry(key: expression, value: item)
              in callback.entries) {
            if (item is! Map || expression.startsWith('x-')) continue;
            items.add((
              name.isEmpty ? 'Callback' : name,
              item,
              '$source/${_encodePointerSegment(expression)}',
            ));
          }
        }
      }
    }

    List<(String, Map, String)> operationsOf(Map item, String pointer) {
      final (resolved, sources) = _resolvePathItem(
        Map<String, dynamic>.from(item),
        pointer,
      );
      return _pathOperations(resolved, sources, specVersion).toList();
    }

    if (webhooks is Map) {
      for (final MapEntry(:key, :value) in webhooks.entries) {
        if (value is! Map) continue;
        final name = toPascalCase(key.toString());
        items.add((
          name.isEmpty ? 'Webhook' : name,
          value,
          '#/webhooks/${_encodePointerSegment(key.toString())}',
        ));
      }
    }
    for (final MapEntry(:key, :value) in paths.entries) {
      if (value is! Map) continue;
      final pointer = '#/paths/${_encodePointerSegment(key)}';
      for (final (_, op, source) in operationsOf(value, pointer)) {
        addCallbacks(op, source);
      }
    }

    // The callbacks of these operations are appended while iterating. Seen
    // ones are skipped, which also ends a callback that refers to itself.
    final found = <(String, String, Map, String)>[];
    final seen = <(String, String)>{};
    for (var i = 0; i < items.length; i++) {
      final (name, item, pointer) = items[i];
      final operations = operationsOf(item, pointer);
      for (final (method, op, source) in operations) {
        if (!seen.add((name, source))) continue;
        found.add((
          operations.length > 1 ? '$name${toPascalCase(method)}' : name,
          method,
          op,
          source,
        ));
        addCallbacks(op, source);
      }
    }

    if (found.any((f) => _inlineModelSuffixes(f.$3, f.$4).isNotEmpty)) {
      _schemaParser.reserveClassNames(unionBranchNames());
    }
    final takenBases = {for (final name in baseNames) toPascalCase(name)};
    final streamOwners = <String>{};
    final result = <OperationItem>[];
    for (final (natural, method, op, pointer) in found) {
      final suffixes = _inlineModelSuffixes(op, pointer);
      var base = natural;
      // Without an inline schema the name is not used.
      if (suffixes.isNotEmpty) {
        var n = 1;
        while (takenBases.contains(toPascalCase(base)) ||
            suffixes.any((s) => _schemaParser.isClassNameTaken('$base$s'))) {
          n++;
          base = '${natural}_${n}_';
        }
        takenBases.add(toPascalCase(base));
        _schemaParser.reserveClassNames([for (final s in suffixes) '$base$s']);
      }
      result.add(
        _parseOperation(
          {
            for (final key in const ['operationId', 'requestBody', 'responses'])
              if (op.containsKey(key)) key: op[key],
          },
          method,
          natural,
          pointer,
          const {},
          const [],
          const [],
          base,
          {'${base}Request'},
          const {},
          takenBases: takenBases,
          streamOwners: streamOwners,
          // Nothing is sent: a GET has the models of all its media types too.
          withAlternatives: true,
        )(),
      );
    }
    return result;
  }

  /// What follows the base name of [op] in the names its inline request and
  /// response schemas may get.
  Set<String> _inlineModelSuffixes(Map op, String pointer) {
    final suffixes = <String>{};
    if (op['requestBody'] case final Map raw) {
      final (body, source) = _followRefs(
        Map<String, dynamic>.from(raw),
        '$pointer/requestBody',
        'request body',
      );
      final content = body['content'];
      if (_isInline(content)) suffixes.add('Request');
      if (content is Map) {
        final mediaTypes = content.keys.map((k) => k.toString()).toList();
        requestMediaTypeSuffixes(
          mediaTypes,
          selectMediaType(mediaTypes),
        ).forEach((mediaType, suffix) {
          if (_isTypedRequestMedia(content, mediaType, source) &&
              _isInline(content, mediaType)) {
            suffixes.add('${suffix}Request');
          }
        });
      }
    }
    if (op['responses'] case final Map responses) {
      for (final MapEntry(:key, :value) in responses.entries) {
        if (value is! Map) continue;
        final (response, _) = _followRefs(
          Map<String, dynamic>.from(value),
          '$pointer/responses/$key',
          'response',
        );
        if (!_isInline(response['content'])) continue;
        suffixes.add(responseSuffix(key.toString()));
        // A `201` that differs from the `200` (see [_ownModelSuffix]).
        if (key.toString() == '201') suffixes.add('Status201Response');
      }
    }
    return suffixes;
  }

  Iterable<(String, Map, String)> _pathOperations(
    Map<String, dynamic> pathItem,
    Map<String, String> sources,
    String specVersion,
  ) sync* {
    final is32 = specVersion.startsWith('3.2');
    for (final method in [..._kStandardMethods, if (is32) 'query']) {
      if (pathItem[method] case final Map operation) {
        yield (method, operation, '${sources[method]}/$method');
      }
    }
    if (pathItem['additionalOperations'] case final Map additional when is32) {
      for (final MapEntry(:key, :value) in additional.entries) {
        if (key is String && value is Map) {
          yield (
            key.toLowerCase(),
            value,
            '${sources['additionalOperations']}/additionalOperations/${_encodePointerSegment(key)}',
          );
        }
      }
    }
  }

  /// The base name of every operation of [paths], keyed by the path it is
  /// mounted on and its pointer: paths referencing one Path Item share the
  /// pointer.
  ///
  /// Two operations that convert to the same one would share their inline
  /// schema names, so the later one is numbered. The standard operations are
  /// named first: a 3.2 `query` or additional operation never takes over a
  /// name one of them already had.
  Map<(String, String), String> _allocateBaseNames(
    Map<String, dynamic> paths,
    String specVersion,
  ) {
    final operations = <(bool, (String, String), String)>[];
    paths.forEach((pathKey, pathItemRaw) {
      if (pathItemRaw is! Map) return;
      final (pathItem, sources) = _resolvePathItem(
        Map<String, dynamic>.from(pathItemRaw),
        '#/paths/${_encodePointerSegment(pathKey.toString())}',
      );
      for (final (method, op, pointer) in _pathOperations(
        pathItem,
        sources,
        specVersion,
      )) {
        operations.add((
          _kStandardMethods.contains(method),
          (pathKey.toString(), pointer),
          operationBaseName(
            op['operationId'] as String?,
            method,
            pathKey.toString(),
          ),
        ));
      }
    });
    final taken = <String>{};
    return {
      for (final first in [true, false])
        for (final (standard, key, natural) in operations)
          if (standard == first)
            // An empty base is left alone: the name registry reports it.
            key: natural.isEmpty ? natural : _uniqueBaseName(natural, taken),
    };
  }

  /// [natural] if no operation took it yet, else `<natural>_<n>_` for the
  /// smallest `n` from 2 that is free; the result is added to [taken].
  ///
  /// The trailing separator keeps the number a word of its own once a suffix
  /// such as `Response` is appended and the whole is converted to a class
  /// name (`GetThing_2_Response` → `GetThing2Response`, where `GetThing2Response`
  /// would become `GetThing2response`). Method names are not affected:
  /// `GetThing_2_` → `getThing2`.
  String _uniqueBaseName(String natural, Set<String> taken) {
    var candidate = natural;
    var n = 1;
    while (!taken.add(candidate)) {
      n++;
      candidate = '${natural}_${n}_';
    }
    return candidate;
  }

  OperationItem Function() _parseOperation(
    Map<String, dynamic> op,
    String method,
    String path,
    String pointer,
    _Parameters pathLevelParams,
    List<ServerObject> pathServers,
    List<SecurityRequirement> documentSecurity,
    String baseName,
    Set<String> modelNames,
    Map<(String, String), String> responseNames, {
    required Set<String> takenBases,
    required Set<String> streamOwners,
    required bool withAlternatives,
  }) {
    final operationId = op['operationId'] as String?;
    final summary = op['summary'] as String?;
    final description = op['description'] as String?;
    final deprecated = op['deprecated'] == true;
    final tags = (op['tags'] as List? ?? []).cast<String>();
    // `security: []` on the operation is an explicit "no credentials"; only a
    // missing key falls back to the document.
    final security = parseSecurity(op['security']) ?? documentSecurity;
    final opServers = parseServers(op['servers']);

    // Operation-level params override path-level params with same name+location
    final opParams = _parseParameters(
      op['parameters'] as List? ?? [],
      pointer,
      baseName,
    );
    final mergedParams = {...pathLevelParams, ...opParams};

    // Request body
    RequestBodyObject? requestBody;
    final requestBodyRaw = op['requestBody'];
    if (requestBodyRaw is Map) {
      final (body, bodyPointer) = _followRefs(
        Map<String, dynamic>.from(requestBodyRaw),
        '$pointer/requestBody',
        'request body',
      );
      requestBody = _parseRequestBody(
        body,
        bodyPointer,
        '${baseName}Request',
        withAlternatives: withAlternatives,
        modelNames: modelNames,
      );
    }

    // Responses
    final responsesRaw = op['responses'] as Map? ?? {};
    final responses = <String, ResponseObject>{};
    // `200` is parsed first: a `201` with a schema of its own must not take
    // the model name of the `200` one (see [_ownModelSuffix]).
    final ordered = [
      for (final first in [true, false])
        for (final entry in responsesRaw.entries)
          if ((entry.key.toString() == '200') == first) entry,
    ];
    (Map<String, dynamic>, String)? response200;
    for (final MapEntry(key: statusCode, value: responseRaw) in ordered) {
      if (responseRaw is! Map) continue;
      final code = statusCode.toString();
      final (response, responsePointer) = _followRefs(
        Map<String, dynamic>.from(responseRaw),
        '$pointer/responses/$statusCode',
        'response',
      );
      if (code == '200') response200 = (response, responsePointer);
      final own = _ownModelSuffix(code, response, responsePointer, response200);
      final modelSuffix =
          responseNames[(baseName, own ?? responseSuffix(code))] ?? own;
      responses[code] = _parseResponse(
        response,
        code,
        responsePointer,
        '$baseName${modelSuffix ?? responseSuffix(code)}',
        baseName,
        modelSuffix,
        takenBases,
        streamOwners,
      );
    }

    return () => OperationItem(
      path: path,
      method: method,
      operationId: operationId,
      summary: summary,
      description: description,
      tags: tags,
      parameters: [for (final build in mergedParams.values) build()],
      requestBody: requestBody,
      responses: responses,
      security: security,
      servers: opServers.isNotEmpty ? opServers : pathServers,
      deprecated: deprecated,
      locations: {
        pointer,
        '#/paths/${_encodePointerSegment(path)}/'
            '${_kStandardMethods.contains(method) || method == 'query' ? method : 'additionalOperations/${pointer.split('/').last}'}',
      },
      baseName: baseName,
    );
  }

  _Parameters _parseParameters(
    List<dynamic> rawList,
    String pointer,
    String owner,
  ) {
    final _Parameters params = {};
    for (var i = 0; i < rawList.length; i++) {
      final raw = rawList[i];
      if (raw is! Map) continue;
      final (paramMap, paramPointer) = _followRefs(
        Map<String, dynamic>.from(raw),
        '$pointer/parameters/$i',
        'parameter',
      );

      final name = paramMap['name'] as String?;
      if (name == null) {
        throw OpenApiParseException(
          'Parameter at index $i is missing required "name" field.',
          jsonPointer: paramPointer,
          sourceSpan: _sourceMap.spanAt(paramPointer),
        );
      }

      // 'in' field — supports 'querystring' for OpenAPI 3.2 (PARSE-08)
      final location = paramMap['in'] as String?;
      if (location == null) {
        throw OpenApiParseException(
          'Parameter "$name" is missing required "in" field.',
          jsonPointer: '$paramPointer/in',
          sourceSpan: _sourceMap.spanAt('$paramPointer/in'),
        );
      }

      // The specification ignores these header parameters, as the media types
      // and the security requirements describe them: the caller may still pass
      // one, but is never made to.
      final isImplicit =
          location == 'header' &&
          const {
            'accept',
            'content-type',
            'authorization',
          }.contains(name.toLowerCase());
      final required =
          !isImplicit &&
          (paramMap['required'] as bool? ?? (location == 'path'));
      final description = paramMap['description'] as String?;
      final style = paramMap['style'] as String?;
      final explode = paramMap['explode'] as bool?;
      final allowReserved = paramMap['allowReserved'] as bool? ?? false;

      // A parameter is described by `schema`, or by `content` with a single
      // media type whose schema types the value.
      String? contentMediaType;
      Object? usedSchema = paramMap['schema'];
      var schemaPointer = '$paramPointer/schema';
      final contentRaw = paramMap['content'];
      if (usedSchema is! Map &&
          usedSchema is! bool &&
          contentRaw is Map &&
          contentRaw.isNotEmpty) {
        contentMediaType = selectMediaType(contentRaw.keys.cast<String>());
        final mediaRaw = contentRaw[contentMediaType];
        usedSchema = mediaRaw is Map ? mediaRaw['schema'] : null;
        schemaPointer =
            '$paramPointer/content/'
            '${_encodePointerSegment(contentMediaType!)}/schema';
      }

      if (usedSchema is bool) {
        usedSchema = _schemaParser.schemaMap(usedSchema, schemaPointer);
      }

      final deprecated =
          paramMap['deprecated'] == true ||
          usedSchema is Map &&
              _refResolver.declaresFlag(
                usedSchema,
                'deprecated',
                schemaPointer,
              );
      final deprecationReason =
          usedSchema is Map
              ? _refResolver.deprecationReason(usedSchema, schemaPointer)
              : null;
      final defaultValue =
          usedSchema is Map && !isImplicit
              ? _refResolver.defaultOf(usedSchema, schemaPointer)?.value
              : null;

      // Only surviving parameters claim names. Cache the result so operations
      // inheriting the same path parameter share a single model.
      late final schema =
          usedSchema is Map
              ? _schemaParser.parseParameter(
                Map<String, dynamic>.from(usedSchema),
                schemaPointer,
                owner,
                name,
              )
              : const PrimitiveSchema(primitiveType: 'string');
      late final parameter = ParameterObject(
        name: name,
        location: location,
        description: description ?? _refSiblingDescription(usedSchema),
        required: required,
        schema: schema,
        style: style,
        explode: explode,
        contentMediaType: contentMediaType,
        allowReserved: allowReserved,
        deprecated: deprecated,
        deprecationReason: deprecationReason,
        defaultValue: defaultValue,
        // A path segment has no way to say `null`.
        isNullable:
            location != 'path' &&
            usedSchema is Map &&
            (usedSchema[r'$ref'] is String && usedSchema['nullable'] == true ||
                _isNullableValueReference(schema)),
      );
      params[(name, location)] = () => parameter;
    }
    return params;
  }

  /// Whether [schema] is `anyOf: [$ref, null]`, or a nullable `allOf: [$ref]`,
  /// around a scalar, an enum or an array: a value that `null` can stand for.
  static bool _isNullableValueReference(SchemaObject schema) =>
      schema is AllOfSchema &&
      schema.name != null &&
      schema.isNullable &&
      !identical(referencedSchema(schema), schema) &&
      switch (aliasTarget(schema)) {
        PrimitiveSchema() || EnumSchema() || ArraySchema() => true,
        _ => false,
      };

  /// The description written next to the `$ref` of a parameter [schema], never
  /// the one of the component it references.
  static String? _refSiblingDescription(Object? schema) =>
      schema is Map && schema[r'$ref'] is String
          ? (schema['description'] ?? schema['summary']) as String?
          : null;

  /// Follows the Reference Object [raw] (`$ref: '#/components/X/Y'`), if it is
  /// one, to the object it stands for, and returns that object with its
  /// pointer. A component may itself be a reference, so the whole chain is
  /// followed: everything the caller reads then comes from the real object, and
  /// errors are reported at its true location. [what] names the object in the
  /// circular-chain error.
  ///
  /// A schema may be a boolean: `true` is read as `{}` and `false` as a schema
  /// that matches nothing, for the parse of the schema itself to report.
  ///
  /// A Reference Object may carry its own `summary` and `description`; they
  /// override the target's (OpenAPI 3.1). Along a chain, the one closest to
  /// the use site wins.
  (Map<String, dynamic>, String) _followRefs(
    Map<String, dynamic> raw,
    String pointer,
    String what,
  ) {
    var map = raw;
    var current = pointer;
    final visited = <String>{};
    final overrides = <String, Object>{};
    while (map[r'$ref'] is String) {
      // Canonical, so an encoded and a plain spelling are one reference and
      // errors point at the location the SourceMap knows.
      final rawRef = map[r'$ref'] as String;
      final ref = _refResolver.location(rawRef, current);
      if (!visited.add(ref)) {
        throw OpenApiParseException(
          'Circular \$ref chain while resolving $what: "$ref".',
          jsonPointer: current,
          sourceSpan: _sourceMap.spanAt(current),
        );
      }
      for (final key in const ['summary', 'description']) {
        final value = map[key];
        if (value is String) overrides.putIfAbsent(key, () => value);
      }
      if (map['deprecated'] == true) overrides['deprecated'] = true;
      map = _refResolver.objectAt(ref, current, booleans: what == 'schema');
      current = ref;
    }
    if (overrides.isNotEmpty) map = {...map, ...overrides};
    return (map, current);
  }

  /// Resolves a Path Item that may be a Reference Object (`components/pathItems`
  /// or any local pointer), and returns the merged item with, for each of its
  /// fields, the pointer of the Path Item that field was read from.
  ///
  /// A `\$ref` may sit next to fields of its own. The result starts from the
  /// referenced item and adds the local fields it does not define; when both
  /// define the same field (an operation, `parameters`, ...) the local one wins,
  /// replacing the referenced one as a whole. Chains apply the rule at every
  /// link. Each field keeps its own source pointer, so an error in a local
  /// field is reported at the local location and one in a referenced field at
  /// the referenced one.
  (Map<String, dynamic>, Map<String, String>) _resolvePathItem(
    Map<String, dynamic> raw,
    String pointer,
  ) {
    // Layers from the local item down to the end of the `\$ref` chain.
    final layers = <(Map<String, dynamic>, String)>[(raw, pointer)];
    final visited = <String>{};
    var (map, current) = layers.first;
    while (map[r'$ref'] is String) {
      // Canonical, so an encoded and a plain spelling are one reference and
      // errors point at the location the SourceMap knows.
      final rawRef = map[r'$ref'] as String;
      final ref = _refResolver.location(rawRef, current);
      if (!visited.add(ref)) {
        throw OpenApiParseException(
          'Circular \$ref chain while resolving path item: "$ref".',
          jsonPointer: current,
          sourceSpan: _sourceMap.spanAt(current),
        );
      }
      map = _refResolver.objectAt(ref, current);
      current = ref;
      layers.add((map, current));
    }

    final merged = <String, dynamic>{};
    final sources = <String, String>{};
    for (final (layer, layerPointer) in layers.reversed) {
      layer.forEach((key, value) {
        if (key == r'$ref') return;
        merged[key] = value;
        sources[key] = layerPointer;
      });
    }
    return (merged, sources);
  }

  RequestBodyObject _parseRequestBody(
    Map<String, dynamic> raw,
    String pointer,
    String owner, {
    required bool withAlternatives,
    required Set<String> modelNames,
  }) {
    final content = raw['content'] as Map? ?? const {};
    final mediaTypes = content.keys.map((k) => k.toString()).toList();
    final primary = selectMediaType(mediaTypes);
    final base = owner.substring(0, owner.length - 'Request'.length);
    final suffixes =
        withAlternatives
            ? _allocateSuffixes(
              base,
              requestMediaTypeSuffixes(mediaTypes, primary),
              modelNames,
            )
            : const <String, String>{};

    RequestBodyObject parseOne(String? mediaType, String suffix) {
      final mediaTypeObject = content[mediaType] as Map?;
      final typed =
          mediaType != null &&
          _isTypedRequestMedia(content, mediaType, pointer);
      return RequestBodyObject(
        description: raw['description'] as String?,
        required: raw['required'] as bool? ?? false,
        mediaType: mediaType,
        schema:
            typed
                ? _parseContentSchema(
                  mediaTypeObject,
                  mediaType,
                  pointer,
                  // `<Base>Request` → `<Base><Suffix>Request`.
                  '$base${suffix}Request',
                )
                : null,
        encoding: _parseEncoding(
          mediaTypeObject?['encoding'],
          '$pointer/content/${_encodePointerSegment(mediaType ?? '')}/encoding',
        ),
        suffix: suffix,
      );
    }

    final body = parseOne(primary, '');
    if (suffixes.isEmpty) return body;
    return RequestBodyObject(
      description: body.description,
      required: body.required,
      mediaType: body.mediaType,
      schema: body.schema,
      encoding: body.encoding,
      alternatives: [
        for (final MapEntry(:key, :value) in suffixes.entries)
          parseOne(key, value),
      ],
    );
  }

  /// The model suffix of the response [code], when its status does not give it:
  /// a `201` whose inline schema differs from the one of the `200` needs a model
  /// of its own. Read from the raw responses, so that the name is reserved
  /// before anything is parsed exactly when it is used.
  ///
  /// [pointer] is where [response] was read from and [response200] carries
  /// its own. Schema and discriminator references are compared by their
  /// targets in the documents that own them.
  String? _ownModelSuffix(
    String code,
    Map<String, dynamic> response,
    String pointer,
    (Map<String, dynamic>, String)? response200,
  ) {
    if (code != '201' || response200 == null) return null;
    final (schema, schemaPointer) = _rawSchema(response, pointer);
    final (schema200, schema200Pointer) = _rawSchema(
      response200.$1,
      response200.$2,
    );
    return _mayNameModel(schema) &&
            _mayNameModel(schema200) &&
            !_sameSchema(
              _schemaWithCanonicalRefs(schema, schemaPointer),
              _schemaWithCanonicalRefs(schema200, schema200Pointer),
            )
        ? 'Status201Response'
        : null;
  }

  /// The raw schema of the content a generated method decodes into a model: the
  /// selected one, if it is JSON, with its pointer below [pointer], the
  /// response it belongs to.
  (Object?, String) _rawSchema(Map<String, dynamic> response, String pointer) {
    final content = response['content'];
    if (content is! Map) return (null, pointer);
    final mediaType = selectMediaType(content.keys.map((k) => k.toString()));
    if (mediaType == null || !_isJsonContent(content, mediaType, pointer)) {
      return (null, pointer);
    }
    final media = content[mediaType];
    return (
      media is Map ? media['schema'] : null,
      '$pointer/content/${_encodePointerSegment(mediaType)}/schema',
    );
  }

  /// Whether the raw [schema] of a response may give the response's name to a
  /// model, its own or the one of its items: not a `$ref`, which has the name
  /// of its target, nor a scalar or a value of any type.
  bool _mayNameModel(Object? schema, {bool includeItems = true}) {
    if (schema is! Map || _isReference(schema)) return false;
    if (schema.containsKey(r'$ref') ||
        ['enum', 'allOf'].any(schema.containsKey)) {
      return true;
    }
    if (schema['anyOf'] ?? schema['oneOf'] case final List members) {
      final values = [
        for (final m in members)
          if (m is! Map || m['type'] != 'null') m,
      ];
      // A lone member beside `null` is that member, made nullable.
      return values.length != 1 ||
          _mayNameModel(values.single, includeItems: includeItems);
    }
    var type = schema['type'];
    if (type is List) {
      final types = type.where((t) => t != 'null').toList();
      if (types.length > 1) return true;
      type = types.isEmpty ? 'null' : types.single;
    }
    return switch (type) {
      'string' || 'integer' || 'number' || 'boolean' || 'null' => false,
      'array' => includeItems && _mayNameModel(schema['items']),
      null when schema.containsKey('items') =>
        includeItems && _mayNameModel(schema['items']),
      null => [
        'properties',
        'additionalProperties',
        'patternProperties',
        'required',
        'const',
      ].any(schema.containsKey),
      _ => true,
    };
  }

  /// Normalizes references at schema nodes. Literal data such as examples and
  /// default values keeps its original map structure.
  Object? _schemaWithCanonicalRefs(Object? schema, String pointer) {
    if (schema is! Map) return schema;
    return {
      for (final MapEntry(:key, :value) in schema.entries)
        key: switch ((key, value)) {
          (r'$ref', final String ref) => _refResolver.referenceForComparison(
            ref,
            pointer,
          ),
          ('discriminator', final Map discriminator)
              when schema['oneOf'] is List || schema['anyOf'] is List =>
            _refResolver.discriminatorForComparison(
              discriminator,
              '$pointer/discriminator',
            ),
          ('properties', final Map properties) => {
            for (final MapEntry(key: name, value: property)
                in properties.entries)
              name: _schemaWithCanonicalRefs(
                property,
                '$pointer/properties/${_encodePointerSegment('$name')}',
              ),
          },
          ('items' || 'additionalProperties', _) => _schemaWithCanonicalRefs(
            value,
            '$pointer/$key',
          ),
          (
            'allOf' || 'anyOf' || 'oneOf' || 'prefixItems',
            final List members,
          ) =>
            [
              for (final (index, member) in members.indexed)
                _schemaWithCanonicalRefs(member, '$pointer/$key/$index'),
            ],
          _ => value,
        },
    };
  }

  /// Whether two schema values agree, with map keys in any order and list
  /// elements in their original order.
  static bool _sameSchema(Object? a, Object? b) => switch ((a, b)) {
    (final Map a, final Map b) =>
      a.length == b.length &&
          a.keys.every((k) => b.containsKey(k) && _sameSchema(a[k], b[k])),
    (final List a, final List b) =>
      a.length == b.length &&
          Iterable<int>.generate(
            a.length,
          ).every((i) => _sameSchema(a[i], b[i])),
    _ => a == b,
  };

  ResponseObject _parseResponse(
    Map<String, dynamic> raw,
    String statusCode,
    String pointer,
    String owner,
    String baseName,
    String? modelSuffix,
    Set<String> takenBases,
    Set<String> streamOwners,
  ) {
    final description = raw['description'] as String?;
    final headers = _parseHeaders(raw['headers'], '$pointer/headers');
    final content = raw['content'] as Map? ?? const {};

    final mediaType = selectMediaType(content.keys.map((k) => k.toString()));
    final isJson =
        mediaType != null && _isJsonContent(content, mediaType, pointer);
    final streamed =
        mediaType == null
            ? null
            : _parseStream(
              content[mediaType],
              mediaType,
              '$pointer/content/${_encodePointerSegment(mediaType)}',
              owner,
            );

    final schema =
        isJson && streamed == null
            ? _parseContentSchema(
              content[mediaType] as Map?,
              mediaType,
              pointer,
              owner,
            )
            : null;
    final links = _parseLinks(raw['links'], '$pointer/links');
    // Only a successful response has methods to stream it with.
    final isSuccess = statusCode.startsWith('2') || statusCode == 'default';
    final suffixes = requestMediaTypeSuffixes(
      content.keys.map((k) => k.toString()),
      mediaType,
    );
    final streams = <String, ResponseObject>{};
    for (final MapEntry(key: other, value: suffix) in suffixes.entries) {
      if (!isSuccess) break;
      // `<Base>Response` → `<Base><Suffix>Response`. The models of an operation
      // or of another stream of this name are not those of the stream.
      final ownerSuffix = owner.substring(baseName.length);
      var base = '$baseName$suffix';
      var n = 1;
      while (takenBases.contains(toPascalCase(base)) ||
          streamOwners.contains(toPascalCase('$base$ownerSuffix'))) {
        n++;
        base = '$baseName${suffix}_${n}_';
      }
      final alternative = _parseStream(
        content[other],
        other,
        '$pointer/content/${_encodePointerSegment(other)}',
        '$base$ownerSuffix',
      );
      if (alternative == null) continue;
      streamOwners.add(toPascalCase('$base$ownerSuffix'));
      streams[suffix] = ResponseObject(
        statusCode: statusCode,
        description: description,
        mediaType: other,
        schema: alternative.$2,
        stream: alternative.$1,
        headers: headers,
        links: links,
        modelSuffix: modelSuffix,
      );
    }
    return ResponseObject(
      statusCode: statusCode,
      description: description,
      mediaType: mediaType,
      schema:
          schema == null
              ? streamed?.$2
              : _schemaParser.nameResponseItems(schema, owner),
      stream: streamed?.$1,
      streams: streams,
      unusedStreams: [
        for (final MapEntry(:key, :value) in content.entries)
          if (value is Map &&
              value.containsKey('itemSchema') &&
              mediaTypeEssence(key.toString()).startsWith('multipart/'))
            key.toString(),
      ],
      headers: headers,
      links: links,
      modelSuffix: modelSuffix,
    );
  }

  /// How the body described by the Media Type Object [media] at [pointer] is
  /// streamed, with the array of its items; null when it is not: [mediaType]
  /// is not a sequential one and there is no `itemSchema`.
  ///
  /// Without an `itemSchema`, `schema` stands for the whole sequence, as an
  /// array. One that is not an array can only describe an item, which is how
  /// documents older than OpenAPI 3.2 type a stream.
  (StreamObject, SchemaObject)? _parseStream(
    Object? media,
    String mediaType,
    String pointer,
    String owner,
  ) {
    // The parts of a multipart body are not lines.
    if (mediaTypeEssence(mediaType).startsWith('multipart/')) return null;
    final declaresItems = media is Map && media.containsKey('itemSchema');
    final format =
        streamFormatOf(mediaType) ??
        (declaresItems ? StreamFormat.lines : null);
    if (format == null) return null;
    final isEvents = format == StreamFormat.serverSentEvents;

    var raw = <String, dynamic>{};
    var source = '$pointer/itemSchema';
    if (declaresItems) {
      if (media['itemSchema'] case final Object item
          when item is Map || item is bool) {
        raw = _schemaParser.schemaMap(item, source);
      }
    } else if (media is Map && media['schema'] == false) {
      _schemaParser.schemaMap(false, '$pointer/schema');
    } else if (media is Map && media['schema'] is Map) {
      raw = Map.from(media['schema'] as Map);
      source = '$pointer/schema';
      var (target, targetPointer) = _followRefs(raw, source, 'schema');
      // An `allOf` of one member is that member.
      final visited = <String>{};
      while (visited.add(targetPointer) &&
          !target.containsKey('type') &&
          !target.containsKey('items')) {
        final members = target['allOf'];
        if (members is! List || members.length != 1) break;
        final member = members.single;
        if (member is! Map) break;
        (target, targetPointer) = _followRefs(
          Map.from(member),
          '$targetPointer/allOf/0',
          'schema',
        );
      }
      final type = target['type'];
      if (type == 'array' ||
          type is List && type.contains('array') ||
          type == null && target.containsKey('items')) {
        final items = target['items'];
        raw = items is Map ? Map.from(items) : {};
        source = '$targetPointer/items';
      } else if (!isEvents && type == 'string') {
        // The text of the whole body says nothing of its items.
        raw = {};
      }
    }

    var isJson = !isEvents;
    var mixedData = false;
    if (isEvents) {
      final (fields, variants) = _eventVariants(raw, source);
      if (fields.isNotEmpty && fields.every(_kEventFields.contains)) {
        final data = <_EventData>[];
        final types = <(Set<String>?, int)>[
          for (final v in variants)
            if (v.data case final found?) (v.names, _indexOfData(data, found)),
        ];
        if (data.length > 1) {
          if (_parseEventUnion(data, types, owner) case final union?) {
            return union;
          }
          mixedData = true;
        }
        final only = data.length == 1 ? data.single : null;
        raw = only?.schema ?? {};
        source = only?.pointer ?? source;
        isJson = only?.isJson ?? false;
        final orNull = only?.orNull;
        if (orNull != null &&
            !_isTextual(
              _schemaParser.parseStreamVariants([(raw, source)]).single,
            )) {
          (raw, source) = orNull;
        }
      }
      // Nothing says that untyped data is JSON.
      if (raw.isEmpty && !isJson) raw = {'type': 'string'};
    }
    final items = _schemaParser.parseStreamItems(raw, source, owner);
    final isText =
        (isEvents
            ? !isJson
            : classifyMediaType(mediaType) == MediaTypeKind.text) &&
        _isTextual((items as ArraySchema).items);
    return (
      StreamObject(format: format, isText: isText, mixedData: mixedData),
      items,
    );
  }

  static bool _isTextual(SchemaObject schema) => switch (aliasTarget(schema)) {
    PrimitiveSchema(:final primitiveType) => primitiveType == 'string',
    EnumSchema(:final enumType) =>
      !const {'integer', 'number', 'boolean'}.contains(enumType),
    _ => false,
  };

  /// The index in [data] of the schema equal to [found], added when missing.
  int _indexOfData(List<_EventData> data, _EventData found) {
    final known = data.indexWhere(
      (d) =>
          d.isJson == found.isJson &&
          _sameSchema(
            _schemaWithCanonicalRefs(d.schema, d.pointer),
            _schemaWithCanonicalRefs(found.schema, found.pointer),
          ),
    );
    if (known >= 0) {
      if (data[known].orNull == null) data[known] = found;
      return known;
    }
    data.add(found);
    return data.length - 1;
  }

  /// The stream of events whose data is one of [data]. [types] pairs the names
  /// of an event, null for any, with the index of its data.
  ///
  /// Null when nothing tells whether the data of an event is text or JSON.
  (StreamObject, SchemaObject)? _parseEventUnion(
    List<_EventData> data,
    List<(Set<String>?, int)> types,
    String owner,
  ) {
    final candidates = <String?, Set<int>>{};
    for (final (names, index) in types) {
      for (final name in names ?? const {null}) {
        candidates.putIfAbsent(name, () => {}).add(index);
      }
    }
    final variants = _schemaParser.parseStreamVariants([
      for (final (:schema, :pointer, :isJson, orNull: _) in data)
        (
          schema.isEmpty && !isJson
              ? <String, dynamic>{'type': 'string'}
              : schema,
          pointer,
        ),
    ]);
    final texts = {
      for (final (index, d) in data.indexed)
        if (!d.isJson && _isTextual(variants[index])) index,
    };
    final isGuessed = candidates.values.any((indexes) => indexes.length > 1);
    if (isGuessed && texts.isNotEmpty) return null;
    final nullables = {
      for (final (index, variant) in variants.indexed)
        // The text of an event is never null.
        if (!texts.contains(index) &&
            (data[index].orNull != null || isNullableThroughAliases(variant)))
          index,
    };
    return (
      StreamObject(
        format: StreamFormat.serverSentEvents,
        events: EventTypes(
          byName: {
            for (final MapEntry(:key, :value) in candidates.entries)
              if (key != null && value.length == 1) key: value.single,
          },
          other: switch (candidates[null]) {
            Set(length: 1, single: final index) => index,
            _ => null,
          },
          texts: texts,
          nullables: nullables,
          isGuessed: isGuessed,
        ),
      ),
      _schemaParser.nameStreamUnion(
        variants,
        owner,
        isNullable: nullables.isNotEmpty,
      ),
    );
  }

  /// The fields of the event and the forms it can take. Only the union of
  /// all fields matters. Keeping it separate lets repeated paths to the same
  /// names and data collapse at each composition, before the next product.
  (Set<String>, Set<_EventVariant>) _eventVariants(
    Map<String, dynamic> raw,
    String pointer,
  ) {
    final fields = <String>{};
    final completed = <String, List<_EventTraversal>>{};
    final parents = <String>{};

    Set<_EventVariant> combine(
      Set<_EventVariant> outer,
      Set<_EventVariant> inner,
    ) =>
        inner.isEmpty
            ? outer
            : {
              for (final a in outer)
                for (final b in inner)
                  (names: b.names ?? a.names, data: b.data ?? a.data),
            };

    _EventTraversal visit(Map<String, dynamic> raw, String pointer) {
      final (schema, source) = _followRefs(raw, pointer, 'schema');
      if (parents.contains(source)) {
        return (variants: const {}, cuts: {source}, expanded: const {});
      }
      final results = completed.putIfAbsent(source, () => []);
      for (final result in results) {
        if (parents.containsAll(result.cuts) &&
            !result.expanded.any(parents.contains)) {
          return result;
        }
      }

      parents.add(source);
      final cuts = <String>{};
      final expanded = <String>{};
      Set<_EventVariant> memberVariants(Map member, String child) {
        final result = visit(Map.from(member), child);
        cuts.addAll(result.cuts);
        expanded.addAll(result.expanded);
        return result.variants;
      }

      final properties = schema['properties'];
      if (properties is Map) fields.addAll(properties.keys.map((k) => '$k'));
      var variants = <_EventVariant>{
        (
          names: switch (properties) {
            {'event': final Map event}
                when !_refResolver.isNever(event, '$source/properties/event') =>
              _eventNames(Map.from(event), '$source/properties/event'),
            _ => null,
          },
          data: switch (properties) {
            {'data': final Map data}
                when !_refResolver.isNever(data, '$source/properties/data') =>
              _eventContent(
                Map.from(data),
                '$source/properties/data',
                <String>{},
              ),
            _ => null,
          },
        ),
      };
      if (schema['allOf'] case final List members) {
        for (final (index, member) in members.indexed) {
          if (member is! Map) continue;
          final found = memberVariants(member, '$source/allOf/$index');
          variants = combine(variants, found);
        }
      }
      for (final key in const ['oneOf', 'anyOf']) {
        if (schema[key] case final List members) {
          final found = <_EventVariant>{};
          for (final (index, member) in members.indexed) {
            if (member is! Map || member['type'] == 'null') continue;
            final child = '$source/$key/$index';
            final choices = memberVariants(member, child);
            if (choices.isEmpty) continue;
            final names = _discriminatorNames(
              schema['discriminator'],
              '$source/discriminator',
              member,
              child,
            );
            for (final variant in choices) {
              found.add((names: variant.names ?? names, data: variant.data));
            }
          }
          variants = combine(variants, found);
        }
      }
      parents.remove(source);
      // A back edge to this schema is internal to this traversal. A subtree
      // without any cycles cannot reach an ancestor on a later visit, so
      // it needs no path checks and contributes no dependencies.
      if (cuts.isNotEmpty || expanded.isNotEmpty) {
        cuts.remove(source);
        expanded.add(source);
      }
      final result = (variants: variants, cuts: cuts, expanded: expanded);
      results.add(result);
      return result;
    }

    final result = visit(raw, pointer);
    return (fields, result.variants);
  }

  /// The values the `event` property [raw] is limited to, if it is.
  Set<String>? _eventNames(Map<String, dynamic> raw, String pointer) {
    final (schema, _) = _followRefs(raw, pointer, 'schema');
    if (schema['const'] case final String name) return {name};
    if (schema['enum'] case final List values) {
      return {...values.whereType<String>()};
    }
    return null;
  }

  /// The names a [discriminator] on `event` gives the `$ref` [member], each
  /// with its pointer.
  Set<String>? _discriminatorNames(
    Object? discriminator,
    String discriminatorPointer,
    Map member,
    String memberPointer,
  ) {
    if (discriminator is! Map || discriminator['propertyName'] != 'event') {
      return null;
    }
    final ref = member[r'$ref'];
    if (ref is! String) return null;
    final target = _refResolver.referenceForComparison(ref, memberPointer);
    final name = (target.$1 ?? ref)
        .split('/')
        .last
        .replaceAll('~1', '/')
        .replaceAll('~0', '~');
    final mapped = {
      if (discriminator['mapping'] case final Map mapping)
        for (final MapEntry(:key, :value) in mapping.entries)
          if (value == name ||
              value is String &&
                  _refResolver.referenceForComparison(
                        value,
                        '$discriminatorPointer/mapping/'
                        '${_encodePointerSegment('$key')}',
                      ) ==
                      target)
            key.toString(),
    };
    return mapped.isEmpty ? {name} : mapped;
  }

  /// What the `data` property [raw] of an event holds: the `contentSchema` of
  /// a string of JSON, else the property itself.
  _EventData _eventContent(
    Map<String, dynamic> raw,
    String pointer,
    Set<String> visited,
  ) {
    final (target, source) = _followRefs(raw, pointer, 'schema');
    if (!visited.add(source)) {
      throw OpenApiParseException(
        'Circular event data schema while resolving "$source".',
        jsonPointer: pointer,
        sourceSpan: _sourceMap.spanAt(pointer),
      );
    }
    final mediaType = target['contentMediaType'];
    if (mediaType is String &&
        classifyMediaType(mediaType) == MediaTypeKind.json) {
      final content = target['contentSchema'];
      return (
        schema: content is Map ? Map.from(content) : {},
        pointer: '$source/contentSchema',
        isJson: true,
        orNull: null,
      );
    }
    for (final key in const ['anyOf', 'oneOf']) {
      if (target[key] case final List members) {
        final values = [
          for (final (index, member) in members.indexed)
            if (_branch(member, '$source/$key/$index') case final branch?)
              (index, branch),
        ];
        // A lone member beside `null` is that member.
        if (values case [(final index, final member)]) {
          final content = _eventContent(
            Map.from(member),
            '$source/$key/$index',
            visited,
          );
          // Beside a string of JSON, `null` is an event without data.
          if (content.isJson || members.length == 1) return content;
          return (
            schema: content.schema,
            pointer: content.pointer,
            isJson: false,
            orNull: (target, source),
          );
        }
      }
    }
    return (schema: raw, pointer: pointer, isJson: false, orNull: null);
  }

  List<LinkObject> _parseLinks(Object? links, String pointer) {
    if (links is! Map) return const [];
    final parsed = <LinkObject>[];
    for (final MapEntry(:key, :value) in links.entries) {
      if (value is! Map) continue;
      final name = key.toString();
      final (link, source) = _followRefs(
        Map<String, dynamic>.from(value),
        '$pointer/${_encodePointerSegment(name)}',
        'link',
      );
      final operationRef = link['operationRef'] as String?;
      parsed.add(
        LinkObject(
          name: name,
          description: link['description'] as String?,
          operationId: link['operationId'] as String?,
          operationRef: operationRef,
          target:
              operationRef == null
                  ? null
                  : _refResolver
                      .referenceForComparison(operationRef, source)
                      .$1,
          parameters: {
            if (link['parameters'] case final Map parameters)
              for (final MapEntry(:key, :value) in parameters.entries)
                key.toString(): value,
          },
          requestBody: link['requestBody'],
          hasRequestBody: link.containsKey('requestBody'),
        ),
      );
    }
    return parsed;
  }

  /// Parses the `schema` of the Media Type Object [mediaTypeObject], found
  /// under `content[mediaType]` of the object at [pointer]. An absent or empty
  /// schema yields null.
  ///
  /// [owner] is the name an inline schema gets as a model (`<Base>Request`,
  /// `<Base>Response`), which prefixes the inline schemas it contains.
  SchemaObject? _parseContentSchema(
    Map? mediaTypeObject,
    String mediaType,
    String pointer,
    String owner,
  ) {
    final schemaRaw = mediaTypeObject?['schema'];
    if (schemaRaw is! Map && schemaRaw is! bool) return null;
    final source =
        '$pointer/content/${_encodePointerSegment(mediaType)}/schema';
    return _schemaParser.parse(
      _schemaParser.schemaMap(schemaRaw, source),
      source,
      owner: owner,
    );
  }

  /// The headers of a response. Their references are resolved, so their
  /// models, dependencies and errors are retained, also for the headers of
  /// a multipart part, which are not generated. `Content-Type` is left out of
  /// the result, as the specification says.
  List<HeaderObject> _parseHeaders(Object? headers, String pointer) {
    if (headers is! Map) return const [];
    final parsed = <HeaderObject>[];
    for (final MapEntry(:key, :value) in headers.entries) {
      if (value is! Map) continue;
      final name = key.toString();
      final (header, source) = _followRefs(
        Map<String, dynamic>.from(value),
        '$pointer/${_encodePointerSegment(name)}',
        'header',
      );
      SchemaObject? parsedSchema;
      if (header['schema'] case final Object schema
          when schema is Map || schema is bool) {
        parsedSchema = _schemaParser.parse(
          _schemaParser.schemaMap(schema, '$source/schema'),
          '$source/schema',
        );
      } else if (header['content'] case final Map content) {
        for (final entry in content.entries) {
          if (entry.value case {
            'schema': final Object schema,
          } when schema is Map || schema is bool) {
            final pointer =
                '$source/content/${_encodePointerSegment(entry.key.toString())}/schema';
            _schemaParser.parse(
              _schemaParser.schemaMap(schema, pointer),
              pointer,
            );
          }
        }
      }
      if (name.toLowerCase() == 'content-type') continue;
      parsed.add(
        HeaderObject(
          name: name,
          description: header['description'] as String?,
          required: header['required'] == true,
          deprecated: header['deprecated'] == true,
          schema: parsedSchema,
        ),
      );
    }
    return parsed;
  }

  Map<String, EncodingObject> _parseEncoding(Object? raw, String pointer) {
    if (raw is! Map) return const {};
    final encodings = <String, EncodingObject>{};
    for (final MapEntry(:key, :value) in raw.entries) {
      if (value is! Map) continue;
      _parseHeaders(
        value['headers'],
        '$pointer/${_encodePointerSegment(key.toString())}/headers',
      );
      encodings[key.toString()] = EncodingObject(
        contentType: value['contentType'] as String?,
        style: value['style'] as String?,
        explode: value['explode'] as bool?,
        allowReserved: value['allowReserved'] as bool? ?? false,
        hasHeaders: value['headers'] is Map,
      );
    }
    return encodings;
  }

  /// Encodes a path segment for use in a JSON Pointer per RFC 6901.
  String _encodePointerSegment(String segment) =>
      segment.replaceAll('~', '~0').replaceAll('/', '~1');
}

/// Parses a `security` value: null when [raw] is not a list (the key is
/// missing), otherwise one [SecurityRequirement] per entry. An empty list is a
/// valid value, and so is an empty entry (`{}`, optional security).
List<SecurityRequirement>? parseSecurity(Object? raw) {
  if (raw is! List) return null;
  return [
    for (final item in raw)
      if (item is Map)
        SecurityRequirement({
          for (final MapEntry(:key, :value) in item.entries)
            key.toString(): [if (value is List) ...value.map((e) => '$e')],
        }),
  ];
}

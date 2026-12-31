part of 'service_generator.dart';

/// A response header as its getter returns it.
final class _Header {
  final String name;
  final String getter;
  final String? description;
  final bool deprecated;

  /// Whether every response of the headers class requires it.
  final bool required;

  /// The Dart type of the value, without `?`.
  final String type;

  /// The expression turning the text `value` into [type]; null for a String.
  final String? decoder;

  /// Spec name of the model [type] is, if it is one.
  final String? model;

  const _Header({
    required this.name,
    required this.getter,
    required this.description,
    required this.deprecated,
    required this.required,
    required this.type,
    required this.decoder,
    required this.model,
  });
}

/// The declarations the responses of one operation add to its service.
final class _Responses {
  /// The headers class of the successful responses, if they declare headers.
  final String? headersClass;
  final List<_Header> headers;

  const _Responses({required this.headersClass, required this.headers});
}

/// How the successful responses of an operation are received and decoded.
final class _SuccessPlan {
  /// The primary response; null when there is nothing to decode.
  final ResponseObject? primary;

  /// Every response the twin tells apart by status, and its body type.
  final List<(ResponseObject, _ReturnType)> bodies;

  /// The `T` of the `ApiResponse<T>` of the twin.
  final String dataType;

  /// What the request asks Dio to deliver.
  final _ResponseKind requested;

  /// The type argument of the Dio call.
  final String dioType;

  /// The type argument the call would have for [primary] alone: unless that
  /// is `dynamic`, Dio is what reads an empty body as null and casts the rest.
  final String primaryShape;

  const _SuccessPlan({
    required this.primary,
    required this.bodies,
    required this.dataType,
    required this.requested,
    required this.dioType,
    this.primaryShape = 'void',
  });

  /// Whether this plan asks `dynamic` of Dio where [primary] alone would not.
  bool get isWidened => dioType == 'dynamic' && primaryShape != 'dynamic';

  /// The plan of the plain method, whose request asks for [kind], the one of
  /// [primary], whatever the other responses are.
  _SuccessPlan asking(_ResponseKind kind) => _SuccessPlan(
    primary: primary,
    bodies: bodies,
    dataType: dataType,
    requested: kind,
    dioType: dioType,
    primaryShape: primaryShape,
  );
}

extension _ResponseGeneration on ServiceGenerator {
  // ---------------------------------------------------------------------------
  // Planning
  // ---------------------------------------------------------------------------

  /// The 2xx responses of [op] or, without any, its `default` one.
  List<ResponseObject> _successResponses(OperationItem op) {
    final success = [
      for (final MapEntry(:key, :value) in op.responses.entries)
        if (_successCode.hasMatch(key)) value,
    ]..sort((a, b) => a.statusCode.compareTo(b.statusCode));
    return success.isNotEmpty
        ? success
        : [if (op.responses['default'] case final fallback?) fallback];
  }

  /// The declarations of each operation, by base name, none of whose class
  /// names is in [taken].
  Map<String, _Responses> _planResponses(
    List<OperationItem> ops,
    Set<String> taken,
  ) => {for (final op in ops) op.baseName: _planResponse(op, taken)};

  _Responses _planResponse(OperationItem op, Set<String> taken) {
    // A base made unique ends in `_2_`, which a class name leaves out.
    var base = op.baseName.replaceAll('_', '');
    if (base.startsWith(RegExp(r'[0-9]'))) base = 'N$base';

    final headers = _planHeaders(_successResponses(op));
    final headersClass =
        headers.isEmpty ? null : uniqueName('${base}ResponseHeaders', taken);
    return _Responses(headersClass: headersClass, headers: headers);
  }

  /// The union of the headers of [responses], by name ignoring case.
  List<_Header> _planHeaders(List<ResponseObject> responses) {
    final byName = <String, List<HeaderObject>>{};
    for (final response in responses) {
      for (final header in response.headers) {
        byName.putIfAbsent(header.name.toLowerCase(), () => []).add(header);
      }
    }
    final declared = byName.values.toList();
    final getters = allocateUniqueNames(
      [for (final list in declared) toMemberIdentifier(list.first.name)],
      // A getter must not shadow what the getters call.
      reserved: {
        ...kReservedMemberNames,
        ...ServiceGenerator._reservedFunctionNames,
      },
    );
    return [
      for (var i = 0; i < declared.length; i++)
        _planHeader(
          declared[i],
          getters[i],
          required:
              declared[i].length == responses.length &&
              declared[i].every((h) => h.required),
        ),
    ];
  }

  _Header _planHeader(
    List<HeaderObject> declared,
    String getter, {
    required bool required,
  }) {
    final types = [for (final h in declared) _headerType(h.schema)];
    // The decoder too: a `date` and a `date-time` are both a `DateTime`.
    final agrees = types.every((t) => t == types.first);
    final type =
        agrees ? types.first : (type: 'String', decoder: null, model: null);
    return _Header(
      name: declared.first.name,
      getter: getter,
      description: declared.map((h) => h.description).nonNulls.firstOrNull,
      deprecated: declared.any((h) => h.deprecated),
      required: required,
      type: type.type,
      decoder: type.decoder,
      model: type.model,
    );
  }

  /// The Dart type of a header of [schema], sent in the `simple` style. What
  /// has no text form stays a `String`.
  ({String type, String? decoder, String? model}) _headerType(
    SchemaObject? schema,
  ) {
    const raw = (type: 'String', decoder: null, model: null);
    if (schema == null) return raw;
    final target = aliasTarget(_effectiveSchema(schema));
    if (target is! ArraySchema) return _headerScalar(schema, 'value') ?? raw;
    final item = _headerScalar(target.items, 'item');
    if (item == null) return raw;
    return (
      type: 'List<${item.type}>',
      decoder:
          "[if (value.trim().isNotEmpty) for (final item in value.split(',')) "
          '${item.decoder?.replaceAll(RegExp(r'\bitem\b'), 'item.trim()') ?? 'item.trim()'}]',
      model: item.model,
    );
  }

  /// The type and decoder of the scalar [schema] held by the text [value];
  /// null when it is not a scalar.
  ({String type, String? decoder, String? model})? _headerScalar(
    SchemaObject schema,
    String value,
  ) {
    ({String type, String? decoder}) parse(String type) => (
      type: type,
      decoder: type == 'String' ? null : '$type.parse($value)',
    );
    final target = aliasTarget(_effectiveSchema(schema));
    if (target is EnumSchema) {
      final wire = parse(switch (target.enumType) {
        'integer' => 'int',
        'number' => 'double',
        'boolean' => 'bool',
        _ => 'String',
      });
      final cls = _enumClassOf(schema, target);
      if (cls == null) {
        return (type: wire.type, decoder: wire.decoder, model: null);
      }
      return (
        type: cls,
        decoder: '$cls.fromJson(${wire.decoder ?? value})',
        model: _classOf(schema) == cls ? schema.name : target.name,
      );
    }
    if (target is! PrimitiveSchema || target.isBinary) return null;
    final type = target.primitiveType;
    final format = target.format;
    if (_scalars.isStrong(type, format)) {
      return (
        type: _scalars.dartType(type, format)!,
        // The value already is a String.
        decoder: _scalars
            .fromJson(type, format, value)!
            .replaceAll('$value as String', value),
        model: null,
      );
    }
    if (type == 'string' && format == 'date-time') {
      return (
        type: 'DateTime',
        decoder:
            _dateTimeConverter == DateTimeConverter.timestamp
                ? 'DateTime.fromMillisecondsSinceEpoch(int.parse($value))'
                : 'DateTime.parse($value)',
        model: null,
      );
    }
    final parsed = parse(switch (type) {
      'integer' => 'int',
      'number' => 'double',
      numericPrimitiveType => 'num',
      'boolean' => 'bool',
      _ => 'String',
    });
    return (type: parsed.type, decoder: parsed.decoder, model: null);
  }

  /// How the successful responses of [op], whose primary body is
  /// [returnType], are received and typed.
  _SuccessPlan _successPlan(OperationItem op, _ReturnType returnType) {
    final primary = _selectPrimary2xx(op);
    if (primary == null) {
      return const _SuccessPlan(
        primary: null,
        bodies: [],
        dataType: 'void',
        requested: _ResponseKind.none,
        dioType: 'void',
      );
    }
    if (_streamOf(op) case final stream?) {
      return _SuccessPlan(
        primary: primary,
        bodies: const [],
        dataType: 'Stream<${_streamItemType(op, stream)}>',
        requested: _ResponseKind.stream,
        dioType: dioRef('ResponseBody'),
        primaryShape: dioRef('ResponseBody'),
      );
    }
    final declared = [
      for (final response in _successResponses(op))
        (response, _returnTypeOf(op, response)),
    ];
    // A HEAD response carries no body, whatever it declares: the twin reads
    // none, so its headers stay reachable.
    final bodies = [
      for (final (response, type) in declared)
        (response, _isHead(op) ? _ReturnType.void$ : type),
    ];
    String bare(String type) =>
        type.endsWith('?') ? type.substring(0, type.length - 1) : type;
    final types = {
      for (final (_, type) in bodies)
        if (!type.isVoid) bare(type.dartType),
    };
    final optional = bodies.any(
      (b) => b.$2.isVoid || b.$2.dartType.endsWith('?'),
    );
    final dataType =
        types.isEmpty
            ? 'void'
            : types.length > 1
            ? 'Object?'
            : '${types.single}${optional ? '?' : ''}';

    final kinds = {
      for (final (response, _) in bodies)
        if (_kindOf(response) != _ResponseKind.none) _kindOf(response),
    };
    // Bytes can be read as anything, and text as JSON, not the other way.
    final requested =
        kinds.contains(_ResponseKind.bytes)
            ? _ResponseKind.bytes
            : kinds.contains(_ResponseKind.text)
            ? _ResponseKind.text
            : kinds.isEmpty
            ? _ResponseKind.none
            : _ResponseKind.json;

    // The request, shared with the plain method, is typed as declared.
    final shapes = {
      for (final (response, type) in declared)
        _shapeOf(type, _kindOf(response)),
    };
    final primaryShape = _shapeOf(returnType, _kindOf(primary));
    // Dio casts the body to the type argument, so it names one only when
    // every response has that shape.
    final dioType =
        shapes.isEmpty
            ? primaryShape
            : shapes.length == 1
            ? shapes.single
            : 'dynamic';
    return _SuccessPlan(
      primary: primary,
      bodies: bodies,
      dataType: dataType,
      requested: requested,
      dioType: dioType,
      primaryShape: primaryShape,
    );
  }

  /// Whether [type] is a `String` read as it is, which the empty one is too.
  bool _isPlainString(_ReturnType type) =>
      !type.isList && !type.isJsonValue && type.decodedClass == 'String';

  /// Whether the decoder of [type], generated for [schema], takes the empty
  /// string. Where it does not, an empty body is no body: null.
  ///
  /// A value of any type takes it too, but keeps an empty body as null: that
  /// needs [parsesEmpty], every method reading the body parsing it itself, so
  /// that a JSON `""` and no body are told apart.
  bool _takesEmptyText(
    _ReturnType type,
    SchemaObject? schema, {
    required bool parsesEmpty,
  }) {
    bool takes(SchemaObject schema) => switch (aliasTarget(
      _effectiveSchema(schema),
    )) {
      final PrimitiveSchema s =>
        s.primitiveType == 'string' &&
            !s.isBinary &&
            (_scalars.isUri(s.primitiveType, s.format) ||
                s.format != 'date-time' &&
                    !_scalars.isStrong(s.primitiveType, s.format)),
      EnumSchema(:final values) => values.contains(''),
      OneOfSchema(:final variants) => variants.any(
        (v) => isUntypedSchema(v) || takes(v),
      ),
      _ => false,
    };
    if (_isPlainString(type)) return true;
    if (schema == null) return false;
    return isUntypedSchema(schema) ? parsesEmpty : takes(schema);
  }

  /// The `ResponseType` a request of [plan] names, if it has to name one.
  String? _responseTypeOf(_SuccessPlan plan) => switch (plan.requested) {
    _ResponseKind.text => 'plain',
    _ResponseKind.bytes => 'bytes',
    _ResponseKind.stream => 'stream',
    // Without a type argument Dio no longer sets `json` by itself, over the
    // one of the `BaseOptions`.
    _ when plan.isWidened => 'json',
    _ => null,
  };

  /// The Dart type a body of [type] has before it is decoded.
  String _shapeOf(_ReturnType type, _ResponseKind kind) {
    if (type.isVoid) return 'void';
    if (kind == _ResponseKind.text) return 'String';
    if (kind == _ResponseKind.bytes) return 'Uint8List';
    // A list of a polymorphic union is still a JSON list at the top level;
    // only its elements are untyped.
    if (!type.isList && type.decodedClass == 'Object?') return 'Object?';
    if (type.isList) return 'List<dynamic>';
    // A polymorphic oneOf may arrive as an object or as a list, and a scalar
    // body is no JSON map either: the decoder decides.
    if (type.isJsonValue ||
        type.scalar != null ||
        _layout.isPolymorphicUnion(type.decodedClass)) {
      return 'dynamic';
    }
    return 'Map<String, dynamic>';
  }

  // ---------------------------------------------------------------------------
  // Method statements
  // ---------------------------------------------------------------------------

  /// The expression giving the body [data] of a response of [kind] the shape
  /// [shape], when the request asked for [requested].
  Expression _bodySource(
    String data, {
    required _ResponseKind kind,
    required _ResponseKind requested,
    required String shape,
    required String dataType,
    required bool emptyIsNull,
    required bool nullIsEmpty,
  }) {
    final undecodedRequest =
        requested == _ResponseKind.text || requested == _ResponseKind.bytes;
    if (kind == _ResponseKind.text && requested == _ResponseKind.bytes) {
      return CodeExpression(Code('_textBody($data)'));
    }
    var source = data;
    var type = dataType;
    if (kind == _ResponseKind.json && undecodedRequest) {
      source = '_jsonBody($data)';
      type = 'dynamic';
    }
    if (emptyIsNull) source = '_emptyAsNull($source)';
    if (nullIsEmpty) source = "$source ?? ''";

    final cast = type != shape && shape != 'dynamic' && shape != 'Object?';
    return CodeExpression(Code(cast ? '$source as $shape?' : source));
  }

  /// The statements of a public method decoding `response.data` as the body
  /// of [response]. With [emptyString], a missing plain string is `''`.
  List<Code> _buildDecodeStatements(
    ResponseObject response,
    _SuccessPlan success, {
    Expression Function(Expression)? wrap,
    _ReturnType? type,
    bool emptyString = false,
  }) {
    final returnType =
        type ?? success.bodies.firstWhere((b) => b.$1 == response).$2;
    final kind = _kindOf(response);
    final shape = _shapeOf(returnType, kind);
    final isJson = kind == _ResponseKind.json;
    final undecoded =
        success.requested == _ResponseKind.text ||
        success.requested == _ResponseKind.bytes;
    // Where Dio would have cast the body, a failure is the one it throws.
    final casts =
        success.isWidened &&
        (shape == 'List<dynamic>' || shape == 'Map<String, dynamic>');
    var source = _bodySource(
      'response.data',
      kind: kind,
      requested: success.requested,
      shape: shape,
      dataType: success.dioType,
      // Dio reads an empty body as null itself when the call names its type.
      emptyIsNull:
          isJson &&
          (undecoded || success.dioType == 'dynamic') &&
          !_takesEmptyText(
            returnType,
            response.schema,
            // The plain method asks for the primary body as JSON.
            parsesEmpty: undecoded && response != success.primary,
          ),
      nullIsEmpty:
          emptyString &&
          isJson &&
          _isPlainString(returnType) &&
          !returnType.isNullable,
    );
    // A body that is no JSON, or of another shape, fails as it does when Dio
    // is what reads it. What the model decoders throw stays outside.
    if (isJson && (undecoded || casts)) {
      source = CodeExpression(
        Code('_readBody(response, () => ${_emit(source)})'),
      );
    }
    // Text read from bytes is never null.
    if (kind == _ResponseKind.text &&
        success.requested == _ResponseKind.bytes) {
      return [(wrap ?? (value) => value)(source).returned.statement];
    }
    return _buildResponseStatements(
      returnType,
      isUndecoded: kind == _ResponseKind.text || kind == _ResponseKind.bytes,
      source: source,
      wrap: wrap ?? (value) => value,
    );
  }

  String _wrapperType(_SuccessPlan success, _Responses responses) =>
      responses.headersClass == null
          ? 'ApiResponse<${success.dataType}>'
          : 'ApiResponseWithHeaders<${success.dataType}, '
              '${responses.headersClass}>';

  /// The statements of a twin returning `response` decoded after its status.
  List<Code> _buildTwinStatements(_SuccessPlan success, _Responses responses) {
    Expression wrap(Expression value) {
      final headers = responses.headersClass;
      return headers == null
          ? refer(
            '_apiResponse<${success.dataType}>',
          ).call([refer('response'), value])
          : refer(
            '_withHeaders<${success.dataType}, $headers>',
          ).call([refer('response'), value, refer('$headers.new')]);
    }

    List<Code> decode(ResponseObject response, _ReturnType type) =>
        type.isVoid || success.primary == null
            ? [wrap(literalNull).returned.statement]
            : _buildDecodeStatements(
              response,
              success,
              wrap: wrap,
              type: type,
              // The primary body reads as in the plain method.
              emptyString: response != success.primary,
            );
    String text(List<Code> code) =>
        Block.of(code).accept(DartEmitter()).toString();

    final primary = success.primary;
    if (primary == null) return [wrap(literalNull).returned.statement];
    final fallback = decode(
      primary,
      success.bodies.firstWhere((b) => b.$1 == primary).$2,
    );
    final decoders = {
      for (final (response, type) in success.bodies)
        response.statusCode.toUpperCase(): decode(response, type),
    };
    final range = decoders.remove('2XX');
    // What an exact code would be decoded as without a case of its own.
    final otherwise = text(range ?? fallback);
    final cases = <String, (List<String>, List<Code>)>{};
    for (final MapEntry(key: code, value: statements) in decoders.entries) {
      final written = text(statements);
      if (written == otherwise || int.tryParse(code) == null) continue;
      cases.putIfAbsent(written, () => ([], statements)).$1.add(code);
    }
    final hasRange = range != null && text(range) != text(fallback);
    if (cases.isEmpty && !hasRange) return fallback;
    return [
      const Code('switch (response.statusCode!) {'),
      for (final (codes, statements) in cases.values) ...[
        Code('case ${codes.join(' || ')}:'),
        ...statements,
      ],
      if (hasRange) ...[const Code('case >= 200 && < 300:'), ...range],
      const Code('default:'),
      ...fallback,
      const Code('}'),
    ];
  }

  /// Twin names, allocated after every method name so that none changes.
  Map<OperationItem, String> _allocateTwinNames(
    List<OperationItem> ops,
    Map<OperationItem, String> methodNames,
  ) {
    final taken = {
      ...ServiceGenerator._reservedFunctionNames,
      ...methodNames.values,
    };
    return {
      for (final op in ops)
        op: uniqueName('${methodNames[op]}WithResponse', taken),
    };
  }

  // ---------------------------------------------------------------------------
  // Declarations
  // ---------------------------------------------------------------------------

  /// The headers classes of [ops].
  List<Spec> _buildResponseDeclarations(
    List<OperationItem> ops,
    Map<String, _Responses> responses,
  ) {
    final specs = <Spec>[];
    final seen = <String>{};
    for (final op in ops) {
      // The request body variants of an operation share its declarations.
      if (!seen.add(op.baseName)) continue;
      final plan = responses[op.baseName]!;
      // On one line: it goes inside `///` comments.
      final name = (op.operationId ?? '${op.method.toUpperCase()} ${op.path}')
          .replaceAll(RegExp(r'\s+'), ' ');
      if (plan.headersClass case final headers?) {
        specs.add(
          _headersClass(
            headers,
            plan.headers,
            'The headers declared by the successful responses of `$name`.',
          ),
        );
      }
    }
    return specs;
  }

  Class _headersClass(String name, List<_Header> headers, String doc) =>
      Class((c) {
        c.docs.add('/// $doc');
        c.name = name;
        c.modifier = ClassModifier.final$;
        c.constructors.add(
          Constructor((ctor) {
            ctor.constant = true;
            ctor.requiredParameters.add(
              Parameter((p) {
                p.name = '_headers';
                p.toThis = true;
              }),
            );
          }),
        );
        c.fields.add(
          Field((f) {
            f.name = '_headers';
            f.type = refer('Map<String, List<String>>');
            f.modifier = FieldModifier.final$;
          }),
        );
        c.methods.addAll([for (final header in headers) _getter(header)]);
      });

  Method _getter(_Header header) => Method((m) {
    m.docs.add('/// The `${header.name}` header.');
    if (header.description case final description?) {
      m.docs.add('///');
      m.docs.addAll(docLines(description));
    }
    if (header.deprecated) {
      m.annotations.add(deprecatedAnnotation(header.description));
    }
    m.name = header.getter;
    m.type = MethodType.getter;
    m.returns = refer('${header.type}${header.required ? '' : '?'}');
    final name = dartStringLiteral(header.name.toLowerCase());
    final read =
        header.required
            ? '_requiredHeader(_headers, $name, ${dartStringLiteral(header.name)})'
            : '_header(_headers, $name)';
    final decoder = header.decoder;
    if (decoder == null) {
      m.lambda = true;
      m.body = Code(read);
    } else {
      m.body = Code(
        'final value = $read;\n'
        'return ${header.required ? decoder : 'value == null ? null : $decoder'};',
      );
    }
  });

  /// The private functions only the responses need, of those [calls] says
  /// the service uses.
  List<Spec> _buildResponseHelpers(bool Function(String) calls) {
    final requiredHeader = calls('_requiredHeader');
    final dio = dioRef;
    return [
      if (calls('_apiResponse'))
        Code('''
ApiResponse<T> _apiResponse<T>(${dio('Response')}<Object?> response, T data) =>
    ApiResponse<T>(
      data: data,
      statusCode: response.statusCode!,
      headers: _headersOf(response.headers),
    );

'''),
      if (calls('_withHeaders'))
        Code('''
ApiResponseWithHeaders<T, H> _withHeaders<T, H>(
  ${dio('Response')}<Object?> response,
  T data,
  H Function(Map<String, List<String>>) typed,
) {
  final headers = _headersOf(response.headers);
  return ApiResponseWithHeaders<T, H>(
    data: data,
    statusCode: response.statusCode!,
    headers: headers,
    typedHeaders: typed(headers),
  );
}

'''),
      if (calls('_errorJson'))
        Code('''
/// The JSON value of an error body, however [request] asked for it.
dynamic _errorJson(${dio('RequestOptions')} request, dynamic data) =>
    request.responseType == ${dio('ResponseType')}.json ? data : _jsonBody(data);

'''),
      if (calls('_emptyAsNull'))
        const Code('''
/// [data], with an empty body as null, which is what Dio makes of one when
/// the call names the type of the body.
dynamic _emptyAsNull(dynamic data) => data == '' ? null : data;

'''),
      if (calls('_readBody') ||
          calls('_jsonItems') ||
          calls('_jsonSequence') ||
          calls('_serverSentEvents'))
        Code('''
/// What [read] returns, failing as the cast of Dio does when the body of
/// [response] has another shape.
T _readBody<T>(${dio('Response')}<Object?> response, T Function() read) {
  try {
    return read();
  } catch (error, stackTrace) {
    Error.throwWithStackTrace(
      _apiException(
        ${dio('DioException')}(
          requestOptions: response.requestOptions,
          error: error,
          stackTrace: stackTrace,
        ),
      ),
      stackTrace,
    );
  }
}

'''),
      if (calls('_header') || requiredHeader)
        const Code('''
/// The field lines of the header [name] as one value.
String? _header(Map<String, List<String>> headers, String name) {
  final values = headers[name];
  return values == null || values.isEmpty ? null : values.join(', ');
}

'''),
      if (requiredHeader)
        const Code('''
String _requiredHeader(
  Map<String, List<String>> headers,
  String name,
  String declared,
) =>
    _header(headers, name) ??
    (throw StateError('Missing response header "\$declared".'));

'''),
    ];
  }
}

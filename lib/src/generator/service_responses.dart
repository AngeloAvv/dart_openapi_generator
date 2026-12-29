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

/// The exception of one declared error response.
final class _ErrorResponse {
  /// The status code, range or `default` of the response.
  final String key;
  final ResponseObject response;
  final String className;
  final String? headersClass;
  final List<_Header> headers;

  const _ErrorResponse({
    required this.key,
    required this.response,
    required this.className,
    required this.headersClass,
    required this.headers,
  });
}

/// The declarations the responses of one operation add to its service.
final class _Responses {
  /// The headers class of the successful responses, if they declare headers.
  final String? headersClass;
  final List<_Header> headers;

  /// Exact codes first, then ranges, then `default`: the order they are
  /// matched in.
  final List<_ErrorResponse> errors;

  /// The private function building the exception of a declared error.
  final String builderName;

  const _Responses({
    required this.headersClass,
    required this.headers,
    required this.errors,
    required this.builderName,
  });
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

  /// Whether an empty body, which a `dynamic` Dio call delivers as `''`, is
  /// read as null.
  final bool emptyIsNull;

  const _SuccessPlan({
    required this.primary,
    required this.bodies,
    required this.dataType,
    required this.requested,
    required this.dioType,
    this.primaryShape = 'void',
    this.emptyIsNull = false,
  });

  /// Whether this plan asks `dynamic` of Dio where [primary] alone would not.
  bool get isWidened => dioType == 'dynamic' && primaryShape != 'dynamic';
}

final _successCode = RegExp(r'^2(\d\d|XX)$', caseSensitive: false);
final _errorCode = RegExp(r'^[1345](\d\d|XX)$', caseSensitive: false);

extension _ResponseGeneration on ServiceGenerator {
  String _lowerFirst(String name) => name[0].toLowerCase() + name.substring(1);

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

  /// The declarations of each operation, by base name. Their class names are
  /// taken after the ones of the models and services, so that none of those
  /// is renamed.
  Map<String, _Responses> _planResponses(
    List<OperationItem> ops,
    ServiceNames services,
  ) {
    final taken = {
      ...kReservedClassNames,
      ..._registry.dartClassNames,
      ...services.classNames,
      _clientClassName,
      'UuidValue',
      'Decimal',
    };
    return {for (final op in ops) op.baseName: _planOperation(op, taken)};
  }

  _Responses _planOperation(OperationItem op, Set<String> taken) {
    // A base made unique ends in `_2_`, which a class name leaves out.
    var base = op.baseName.replaceAll('_', '');
    if (base.startsWith(RegExp(r'[0-9]'))) base = 'N$base';

    final success = _successResponses(op);
    final headers = _planHeaders(success);
    final headersClass =
        headers.isEmpty ? null : uniqueName('${base}ResponseHeaders', taken);

    final hasSuccessCode = op.responses.keys.any(_successCode.hasMatch);
    int rank(String key) =>
        key == 'default'
            ? 2
            : key.toUpperCase().endsWith('XX')
            ? 1
            : 0;
    final keys = [
      for (final key in op.responses.keys)
        // Without a 2xx, `default` is the successful response.
        if (_errorCode.hasMatch(key) || (key == 'default' && hasSuccessCode))
          key,
    ]..sort((a, b) {
      final byRank = rank(a).compareTo(rank(b));
      return byRank != 0 ? byRank : a.compareTo(b);
    });
    final errors = <_ErrorResponse>[];
    for (final key in keys) {
      final response = op.responses[key]!;
      final label = key == 'default' ? 'Default' : key.toUpperCase();
      final declared = _planHeaders([response]);
      errors.add(
        _ErrorResponse(
          key: key,
          response: response,
          className: uniqueName('$base${label}Exception', taken),
          headersClass:
              declared.isEmpty
                  ? null
                  : uniqueName('$base${label}Headers', taken),
          headers: declared,
        ),
      );
    }
    return _Responses(
      headersClass: headersClass,
      headers: headers,
      errors: errors,
      builderName: uniqueName('_${_lowerFirst(base)}Error', taken),
    );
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
    final agrees = types.every((t) => t.type == types.first.type);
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
    // A body-less response, which answers with nothing, is no number.
    final scalar =
        returnType.scalar?.primitiveType ??
        (returnType.isJsonValue ? returnType.decoder : null);
    final emptyIsNull =
        dioType == 'dynamic' &&
        (primaryShape != 'dynamic' ||
            (bodies.any((b) => b.$2.isVoid) &&
                scalar != null &&
                scalar != 'string'));
    return _SuccessPlan(
      primary: primary,
      bodies: bodies,
      dataType: dataType,
      requested: requested,
      dioType: dioType,
      primaryShape: primaryShape,
      emptyIsNull: emptyIsNull,
    );
  }

  bool _isHead(OperationItem op) => op.method.toLowerCase() == 'head';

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
    bool emptyIsNull = false,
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
    } else if (kind == _ResponseKind.json && emptyIsNull) {
      source = '_emptyAsNull($data)';
    }
    final cast = type != shape && shape != 'dynamic' && shape != 'Object?';
    return CodeExpression(Code(cast ? '$source as $shape?' : source));
  }

  /// The statements of a public method decoding `response.data` as the body
  /// of [response].
  List<Code> _buildDecodeStatements(
    ResponseObject response,
    _SuccessPlan success, {
    Expression Function(Expression)? wrap,
    _ReturnType? type,
  }) {
    final returnType =
        type ?? success.bodies.firstWhere((b) => b.$1 == response).$2;
    final kind = _kindOf(response);
    final shape = _shapeOf(returnType, kind);
    var source = _bodySource(
      'response.data',
      kind: kind,
      requested: success.requested,
      shape: shape,
      dataType: success.dioType,
      emptyIsNull: success.emptyIsNull,
    );
    // Where Dio would have cast the body, a failure is the one it throws.
    if (success.isWidened &&
        kind == _ResponseKind.json &&
        (shape == 'List<dynamic>' || shape == 'Map<String, dynamic>')) {
      source = CodeExpression(
        Code('_readBody(response, () => ${_emit(source)})'),
      );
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
            : _buildDecodeStatements(response, success, wrap: wrap, type: type);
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

  /// The dartdoc lines listing what a method throws.
  List<String> _throwsDocs(_Responses responses) => [
    for (final error in responses.errors)
      for (final line in _wrapDoc(_throwsLine(error))) '/// $line',
    for (final line in _wrapDoc(
      'Throws [ApiResponseException] for any other rejected status, and '
      '[ApiTransportException] when no response arrives.',
    ))
      '/// $line',
  ];

  String _throwsLine(_ErrorResponse error) {
    final status =
        error.key == 'default' ? 'any other error status' : error.key;
    final description = (error.response.description ?? '')
        .trim()
        .split(RegExp(r'\r?\n\s*\n'))
        .first
        .replaceAll(RegExp(r'\s+'), ' ');
    return 'Throws [${error.className}] on $status'
        '${description.isEmpty ? '.' : ': $description'}';
  }

  // ---------------------------------------------------------------------------
  // Declarations
  // ---------------------------------------------------------------------------

  /// The headers and exception classes of [ops], with what builds them.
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
      final name = op.operationId ?? '${op.method.toUpperCase()} ${op.path}';
      if (plan.headersClass case final headers?) {
        specs.add(
          _headersClass(
            headers,
            plan.headers,
            'The headers declared by the successful responses of `$name`.',
          ),
        );
      }
      final success = _successPlan(
        op,
        _selectPrimary2xx(op) == null
            ? _ReturnType.void$
            : _returnTypeOf(op, _selectPrimary2xx(op)!),
      );
      final requested = success.requested;
      final decoders = <Spec>[];
      final arms = <String>[];
      var hasBody = false;
      for (final error in plan.errors) {
        final kind = _kindOf(error.response);
        final type =
            !_isHead(op) &&
                    (kind == _ResponseKind.json || kind == _ResponseKind.text)
                ? _returnTypeOf(op, error.response)
                : null;
        if (error.headersClass case final headers?) {
          specs.add(
            _headersClass(
              headers,
              error.headers,
              'The headers of [${error.className}].',
            ),
          );
        }
        specs.add(_exceptionClass(error, type?.dartType, name));
        String? body;
        if (type != null) {
          hasBody = true;
          final decoder = '_${_lowerFirst(error.className)}Body';
          if (kind == _ResponseKind.text) {
            body = '_textBody(data)!';
          } else {
            final source =
                requested == _ResponseKind.text ||
                        requested == _ResponseKind.bytes
                    ? '_jsonBody(data)'
                    : success.dioType == 'dynamic'
                    ? '_emptyAsNull(data)'
                    : 'data';
            body = '$decoder($source)';
            decoders.add(_bodyDecoder(decoder, type, error.className));
          }
        }
        final upper = error.key.toUpperCase();
        final pattern =
            error.key == 'default'
                ? '_'
                : upper.endsWith('XX')
                ? '>= ${upper[0]}00 && < ${int.parse(upper[0]) + 1}00'
                : error.key;
        // A rejected 2xx is not one of the declared errors.
        if (error.key == 'default') arms.add('>= 200 && < 300 => null');
        arms.add(
          '$pattern => ${error.className}(cause: e, '
          'stackTrace: e.stackTrace, method: e.requestOptions.method, '
          'uri: e.requestOptions.uri, statusCode: status, headers: headers, '
          'rawBody: e.response?.data${body == null ? '' : ', body: $body'},)',
        );
      }
      if (plan.errors.isEmpty) continue;
      if (plan.errors.last.key != 'default') arms.add('_ => null');
      final switched = 'return switch (status) { ${arms.join(', ')}, };';
      specs.add(
        Method((m) {
          m.docs.addAll([
            '/// The exception of the error `$name` declares for [status], or null when',
            '/// it declares none or the body does not decode.',
          ]);
          m.name = plan.builderName;
          m.returns = refer('ApiResponseException?');
          m.requiredParameters.addAll([
            Parameter((p) {
              p.name = 'e';
              p.type = refer(dioRef('DioException'));
            }),
            Parameter((p) {
              p.name = 'status';
              p.type = refer('int');
            }),
            Parameter((p) {
              p.name = 'headers';
              p.type = refer('Map<String, List<String>>');
            }),
          ]);
          m.body =
              hasBody
                  ? Code(
                    'final data = e.response?.data;\n'
                    'try { $switched } catch (_) {\n'
                    '  // A body that does not decode must not hide the HTTP error.\n'
                    '  return null;\n}',
                  )
                  : Code(switched);
        }),
      );
      specs.addAll(decoders);
    }
    return specs;
  }

  Method _bodyDecoder(String name, _ReturnType type, String className) =>
      Method((m) {
        m.docs.add('/// Decodes the body of [$className].');
        m.name = name;
        m.returns = refer(type.dartType);
        m.requiredParameters.add(
          Parameter((p) {
            p.name = 'source';
            p.type = refer('dynamic');
          }),
        );
        final shape = _shapeOf(type, _ResponseKind.json);
        m.body = Block.of(
          _buildResponseStatements(
            type,
            isUndecoded: false,
            source: CodeExpression(
              Code(
                shape == 'dynamic' || shape == 'Object?'
                    ? 'source'
                    : 'source as $shape?',
              ),
            ),
            wrap: (value) => value,
          ),
        );
      });

  Class _exceptionClass(
    _ErrorResponse error,
    String? bodyType,
    String operation,
  ) => Class((c) {
    final status = error.key == 'default' ? '`default`' : '`${error.key}`';
    c.docs.add('/// The $status response of `$operation`.');
    if (error.response.description case final description?) {
      c.docs.add('///');
      c.docs.addAll(docLines(description));
    }
    c.name = error.className;
    c.modifier = ClassModifier.final$;
    c.extend = refer('ApiResponseException');
    c.constructors.add(
      Constructor((ctor) {
        ctor.constant = true;
        ctor.optionalParameters.addAll([
          for (final name in const [
            'cause',
            'stackTrace',
            'method',
            'uri',
            'statusCode',
            'headers',
            'rawBody',
          ])
            Parameter((p) {
              p.name = name;
              p.toSuper = true;
              p.named = true;
              p.required = name != 'rawBody';
            }),
          if (bodyType != null)
            Parameter((p) {
              p.name = 'body';
              p.toThis = true;
              p.named = true;
              p.required = true;
            }),
        ]);
      }),
    );
    if (bodyType != null) {
      c.fields.add(
        Field((f) {
          f.docs.add('/// The decoded body.');
          f.name = 'body';
          f.type = refer(bodyType);
          f.modifier = FieldModifier.final$;
        }),
      );
    }
    if (error.headersClass case final headers?) {
      c.methods.add(
        Method((m) {
          m.docs.add('/// The declared headers.');
          m.name = 'typedHeaders';
          m.type = MethodType.getter;
          m.returns = refer(headers);
          m.lambda = true;
          m.body = Code('$headers(headers)');
        }),
      );
    }
  });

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

  /// The private functions [source] calls, and whether they need
  /// `dart:convert`.
  ({List<Spec> specs, bool needsConvert}) _buildHelpers(String source) {
    bool calls(String name) =>
        RegExp('(?<![\\w\$])$name(<[^()]*>)?\\(').hasMatch(source);
    final withHeaders = calls('_withHeaders');
    final jsonBody = calls('_jsonBody');
    final textBody = calls('_textBody');
    final requiredHeader = calls('_requiredHeader');
    final dio = dioRef;
    return (
      needsConvert: jsonBody || textBody,
      specs: [
        Code('''
/// The [ApiException] standing for [e]; [declared] builds the exception of a
/// declared error response.
ApiException _apiException(
  ${dio('DioException')} e, [
  ApiResponseException? Function(
    ${dio('DioException')} e,
    int status,
    Map<String, List<String>> headers,
  )? declared,
]) {
  final request = e.requestOptions;
  final response = e.response;
  final status = response?.statusCode;
  if (e.type == ${dio('DioExceptionType')}.badResponse &&
      response != null &&
      status != null) {
    final headers = _headersOf(response.headers);
    return declared?.call(e, status, headers) ??
        ApiResponseException(
          cause: e,
          stackTrace: e.stackTrace,
          method: request.method,
          uri: request.uri,
          statusCode: status,
          headers: headers,
          rawBody: response.data,
        );
  }
  return ApiTransportException(
    cause: e,
    stackTrace: e.stackTrace,
    method: request.method,
    uri: request.uri,
    kind: switch (e.type) {
      ${dio('DioExceptionType')}.cancel => ApiTransportErrorKind.cancelled,
      ${dio('DioExceptionType')}.connectionError => ApiTransportErrorKind.connection,
      ${dio('DioExceptionType')}.badCertificate =>
        ApiTransportErrorKind.badCertificate,
      // By name: Dio adds kinds of timeout over time.
      _ when e.type.name.endsWith('Timeout') => ApiTransportErrorKind.timeout,
      _ => ApiTransportErrorKind.unknown,
    },
  );
}

'''),
        Code('''
/// [headers] with lower-case names, unmodifiable.
Map<String, List<String>> _headersOf(${dio('Headers')} headers) =>
    Map.unmodifiable({
      for (final MapEntry(:key, :value) in headers.map.entries)
        key.toLowerCase(): List<String>.unmodifiable(value),
    });

'''),
        if (calls('_apiResponse'))
          Code('''
ApiResponse<T> _apiResponse<T>(${dio('Response')}<Object?> response, T data) =>
    ApiResponse<T>(
      data: data,
      statusCode: response.statusCode!,
      headers: _headersOf(response.headers),
    );

'''),
        if (withHeaders)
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
        if (jsonBody)
          const Code('''
/// The JSON value of a body received as text or bytes; null when empty.
dynamic _jsonBody(dynamic data) {
  final text = data is List<int> ? utf8.decode(data) : data;
  if (text is! String) return text;
  return text.isEmpty ? null : jsonDecode(text);
}

'''),
        if (calls('_emptyAsNull'))
          const Code('''
/// [data], with an empty body as null, which is what Dio makes of one when
/// the call names the type of the body.
dynamic _emptyAsNull(dynamic data) => data == '' ? null : data;

'''),
        if (calls('_readBody'))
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
        if (textBody)
          const Code('''
/// The text of a body, received as text or bytes.
String? _textBody(Object? data) =>
    data is List<int> ? utf8.decode(data) : data as String?;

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
      ],
    );
  }
}

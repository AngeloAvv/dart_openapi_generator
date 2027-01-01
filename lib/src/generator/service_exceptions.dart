part of 'service_generator.dart';

/// The exception of one declared error response.
final class _ErrorResponse {
  /// The status code, range or `default` of the response.
  final String key;
  final ResponseObject response;
  final String className;

  const _ErrorResponse({
    required this.key,
    required this.response,
    required this.className,
  });
}

/// The declarations the errors of one operation add to its service.
final class _Errors {
  /// Exact codes first, then ranges, then `default`: the order they are
  /// matched in.
  final List<_ErrorResponse> responses;

  /// The private function building the exception of a declared error.
  final String builderName;

  /// Whether that function has to be told what the body was asked as, which
  /// not every method of the operation does alike.
  final bool readsResponseType;

  const _Errors({
    required this.responses,
    required this.builderName,
    this.readsResponseType = false,
  });

  _Errors readingResponseType() => _Errors(
    responses: responses,
    builderName: builderName,
    readsResponseType: true,
  );
}

final _successCode = RegExp(r'^2(\d\d|XX)$', caseSensitive: false);
final _errorCode = RegExp(r'^[1345](\d\d|XX)$', caseSensitive: false);

extension _ExceptionGeneration on ServiceGenerator {
  String _lowerFirst(String name) => name[0].toLowerCase() + name.substring(1);

  bool _isHead(OperationItem op) => op.method.toLowerCase() == 'head';

  // ---------------------------------------------------------------------------
  // Planning
  // ---------------------------------------------------------------------------

  /// The declarations of each operation, by base name, none of whose class
  /// names is in [taken].
  Map<String, _Errors> _planErrors(
    List<OperationItem> ops,
    Set<String> taken,
  ) => {for (final op in ops) op.baseName: _planOperation(op, taken)};

  _Errors _planOperation(OperationItem op, Set<String> taken) {
    // A base made unique ends in `_2_`, which a class name leaves out.
    var base = op.baseName.replaceAll('_', '');
    if (base.startsWith(RegExp(r'[0-9]'))) base = 'N$base';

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
    return _Errors(
      responses: [
        for (final key in keys)
          _ErrorResponse(
            key: key,
            response: op.responses[key]!,
            className: uniqueName(
              '$base${key == 'default' ? 'Default' : key.toUpperCase()}'
              'Exception',
              taken,
            ),
          ),
      ],
      builderName: uniqueName('_${_lowerFirst(base)}Error', taken),
    );
  }

  /// The dartdoc lines listing what a method throws.
  List<String> _throwsDocs(_Errors errors) => [
    for (final error in errors.responses)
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

  bool _isRaw(_SuccessPlan plan) =>
      plan.requested == _ResponseKind.text ||
      plan.requested == _ResponseKind.bytes ||
      plan.requested == _ResponseKind.stream;

  /// Whether only some of the methods of [op], one of the [ops] of a service,
  /// have the error body decoded by the transport. The plain method may ask
  /// for another body than the twin, and so does the method of a stream the
  /// response can also be read as.
  bool _isSplit(OperationItem op, List<OperationItem> ops) {
    final primary = _selectPrimary2xx(op);
    if (primary == null) return false;
    final success = _successPlan(op, _returnTypeOf(op, primary));
    final undecoded = _isRaw(success);
    return undecoded != _isRaw(success.asking(_responseKind(op))) ||
        ops.any(
          (o) =>
              o.baseName == op.baseName &&
              (undecoded
                  ? _streamOf(op) != null && _streamOf(o) == null
                  : _streamOf(o) != null),
        );
  }

  /// The [errors] of [ops], told apart by what their functions have to read.
  Map<String, _Errors> _errorsOf(
    List<OperationItem> ops,
    Map<String, _Errors> errors,
  ) {
    final result = <String, _Errors>{};
    for (final op in ops) {
      // The first of the variants is the one its declarations are built from.
      if (result.containsKey(op.baseName)) continue;
      final plan = errors[op.baseName]!;
      final readsJson =
          !_isHead(op) &&
          plan.responses.any((e) => _kindOf(e.response) == _ResponseKind.json);
      result[op.baseName] =
          readsJson && _isSplit(op, ops) ? plan.readingResponseType() : plan;
    }
    return result;
  }

  // ---------------------------------------------------------------------------
  // Declarations
  // ---------------------------------------------------------------------------

  /// The exception classes of [ops] and what builds them.
  List<Spec> _buildExceptionDeclarations(
    List<OperationItem> ops,
    Map<String, _Errors> errors,
  ) {
    final specs = <Spec>[];
    final seen = <String>{};
    for (final op in ops) {
      // The request body variants of an operation share its declarations.
      if (!seen.add(op.baseName)) continue;
      final plan = errors[op.baseName]!;
      if (plan.responses.isEmpty) continue;
      // On one line: it goes inside `///` comments.
      final name = (op.operationId ?? '${op.method.toUpperCase()} ${op.path}')
          .replaceAll(RegExp(r'\s+'), ' ');
      final primary = _selectPrimary2xx(op);
      final success = _successPlan(
        op,
        primary == null ? _ReturnType.void$ : _returnTypeOf(op, primary),
      );
      final undecoded = _isRaw(success);
      final isSplit = _isSplit(op, ops);
      final decoders = <Spec>[];
      final arms = <String>[];
      var hasBody = false;
      var readsData = false;
      for (final error in plan.responses) {
        final kind = _kindOf(error.response);
        // A HEAD response carries no body, whatever it declares.
        final type =
            !_isHead(op) &&
                    (kind == _ResponseKind.json || kind == _ResponseKind.text)
                ? _returnTypeOf(op, error.response)
                : null;
        specs.add(_exceptionClass(error, type?.dartType, name));
        String? body;
        if (type != null) {
          hasBody = true;
          if (kind == _ResponseKind.text) {
            body = '_textBody(e.rawBody)';
          } else {
            final decoder = '_${_lowerFirst(error.className)}Body';
            // A transport delivers a JSON `""` and an absent body alike, as an
            // empty text or as null: a string that cannot be null is then
            // empty.
            final keeps = _takesEmptyText(
              type,
              error.response.schema,
              parsesEmpty: undecoded && !isSplit,
            );
            final data = keeps ? 'e.rawBody' : 'data';
            readsData = readsData || !keeps;
            var source =
                isSplit
                    ? '_errorJson(responseType, $data)'
                    : undecoded
                    ? '_jsonBody($data)'
                    : data;
            // Parsed here, `""` is still the empty string.
            if (!keeps && (isSplit || undecoded)) {
              source = '_emptyAsNull($source)';
            }
            if (_isPlainString(type) && !type.isNullable) {
              source = "$source ?? ''";
            }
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
          '$pattern => ${error.className}(cause: e.cause, '
          'stackTrace: e.stackTrace, method: e.method, '
          'uri: e.uri, statusCode: e.statusCode, headers: e.headers, '
          'rawBody: e.rawBody${body == null ? '' : ', body: $body'},)',
        );
      }
      if (plan.responses.last.key != 'default') arms.add('_ => null');
      final switched = 'return switch (e.statusCode) { ${arms.join(', ')}, };';
      specs.add(
        Method((m) {
          m.docs.addAll([
            '/// The exception of the error `$name` declares for the status of [e], or',
            '/// null when it declares none or the body does not decode.',
          ]);
          m.name = plan.builderName;
          m.returns = refer('ApiResponseException?');
          m.requiredParameters.addAll([
            Parameter((p) {
              p.name = 'e';
              p.type = refer('ApiResponseException');
            }),
            if (plan.readsResponseType)
              Parameter((p) {
                p.name = 'responseType';
                p.type = refer('ApiResponseType');
              }),
          ]);
          m.body =
              hasBody
                  ? Code(
                    '${!readsData ? '' : "// An empty JSON body arrives as text.\nfinal data = e.rawBody == '' ? null : e.rawBody;\n"}'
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
  });

  List<Spec> _buildHelpers(bool jsonBody, bool textBody) {
    return [
      if (jsonBody)
        const Code('''
/// The JSON value of a body received as text or bytes; null when empty.
dynamic _jsonBody(dynamic data) {
  final text = data is List<int> ? utf8.decode(data) : data;
  if (text is! String) return text;
  return text.isEmpty ? null : jsonDecode(text);
}

'''),
      if (textBody)
        const Code('''
/// The text of a body, received as text or bytes; empty when there is none.
/// Malformed UTF-8 does not fail.
String _textBody(Object? data) =>
    data is List<int>
        ? utf8.decode(data, allowMalformed: true)
        : data as String? ?? '';

'''),
    ];
  }
}

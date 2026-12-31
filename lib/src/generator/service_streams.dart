part of 'service_generator.dart';

extension _StreamGeneration on ServiceGenerator {
  /// How the successful response of [op] is streamed; null when it is not.
  StreamObject? _streamOf(OperationItem op) =>
      _isHead(op) ? null : _selectPrimary2xx(op)?.stream;

  /// The type of the items of the [stream] of [op].
  String _streamItemType(OperationItem op, StreamObject stream) {
    final primary = _selectPrimary2xx(op)!;
    final item =
        _jsonReturnType(
          primary.schema!,
          op,
          responseModelSuffix(primary),
        ).decodedClass;
    return stream.format == StreamFormat.serverSentEvents
        ? 'ApiServerSentEvent<$item>'
        : item;
  }

  /// Reports what the responses of [op] declare and its method leaves out.
  void _warnStreams(OperationItem op, ResponseObject primary) {
    final label = _opLabel(op);
    if (!_isHead(op) && primary.unusedStreams.isNotEmpty) {
      onWarning?.call(
        'Operation "$label": the ${primary.statusCode} response is read as '
        '"${primary.mediaType}"; the parts of '
        '"${primary.unusedStreams.join('", "')}" are not streamed.',
      );
    }
    final stream = _streamOf(op);
    if (stream == null) return;
    if (stream.mixedData) {
      onWarning?.call(
        'Operation "$label": the events of the ${primary.statusCode} response '
        'declare "data" of several types that their names do not tell apart — '
        'returning it as a String.',
      );
    }
    final others = [
      for (final response in _successResponses(op))
        if (response != primary && response.kind != null) response.statusCode,
    ];
    if (others.isNotEmpty) {
      onWarning?.call(
        'Operation "$label" streams its ${primary.statusCode} response: the '
        'body of ${others.join(', ')} is read as the same stream.',
      );
    }
  }

  /// The dartdoc paragraphs of a method returning [stream].
  List<String> _streamDocs(OperationItem op, StreamObject stream) => [
    'Streams the ${switch (stream.format) {
          StreamFormat.serverSentEvents => 'events',
          StreamFormat.lines => 'lines',
          StreamFormat.jsonSequence => 'JSON texts',
        }} of the `${_selectPrimary2xx(op)!.mediaType}` response body as they '
        'arrive. Cancelling the subscription closes the connection; '
        'cancelling [cancelToken] also ends the stream with an error.',
    '[receiveTimeout] limits the wait for the response and between two chunks '
        'of it. There is no limit by default; null applies the one of the '
        'client.',
  ];

  /// The `return` of the twin: `response` with the [stream] of its items, each
  /// decoded as an item of the list [items].
  Code _streamStatement(
    StreamObject stream,
    _ReturnType items,
    _SuccessPlan success,
    _Responses responses,
  ) {
    final decode = '(dynamic e) => ${items.itemDecoder}';
    final type = items.decodedClass;
    final events = stream.events;
    final source = switch (stream.format) {
      StreamFormat.serverSentEvents when events != null =>
        '_serverSentEvents<$type>(response, '
            '(event, text) { ${_eventSwitch(success.primary!, events)} })',
      StreamFormat.serverSentEvents =>
        '_serverSentEvents<$type>(response, (event, text) { '
            'final dynamic e = ${stream.isText ? 'text' : '_jsonData(response, text)'}; '
            'return ${items.itemDecoder}; })',
      StreamFormat.lines when stream.isText =>
        '_bodyLines(response).map<$type>($decode)',
      StreamFormat.lines => '_jsonItems(response).map<$type>($decode)',
      StreamFormat.jsonSequence =>
        '_jsonSequence(response).map<$type>($decode)',
    };
    final headers = responses.headersClass;
    return Code(
      headers == null
          ? 'return _apiResponse<${success.dataType}>(response, $source);'
          : 'return _withHeaders<${success.dataType}, $headers>'
              '(response, $source, $headers.new);',
    );
  }

  /// The variants of the union of the `data` of the events of [response], by
  /// index.
  Map<int, OneOfBranch> _eventBranches(ResponseObject response) {
    final union = aliasTarget((response.schema! as ArraySchema).items);
    return {
      for (final branch in _layout.oneOfPlan.branchesOf(union.name!))
        branch.index: branch,
    };
  }

  String? _branchName(OneOfBranch? branch) => switch (branch) {
    ReusedRefBranch(:final specName) ||
    InlineObjectBranch(:final specName) ||
    ValueBranch(:final specName) => specName,
    SkippedBranch() || null => null,
  };

  /// The statements returning the `text` of an `event` decoded as the variant
  /// of its name. Not a `switch` expression: before Dart 3.3 the type of one
  /// is not the union its cases share.
  String _eventSwitch(ResponseObject response, EventTypes events) {
    final branches = _eventBranches(response);
    String? decode(int? index) {
      final branch = branches[index];
      final name = _branchName(branch);
      if (name == null) return null;
      final cls = _registry.dartClassName(name);
      if (events.texts.contains(index)) return 'return $cls.fromJson(text);';
      return _dataStatements(
        cls,
        isMap: branch is! ValueBranch && !_layout.isPolymorphicUnion(cls),
        isNullable: events.nullables.contains(index),
      );
    }

    final arms = <String, List<String>>{};
    for (final MapEntry(key: name, value: index) in events.byName.entries) {
      if (decode(index) case final decoder?) {
        arms.putIfAbsent(decoder, () => []).add(dartStringLiteral(name));
      }
    }
    final union = _registry.dartClassName(
      aliasTarget((response.schema! as ArraySchema).items).name!,
    );
    final fallback =
        events.isGuessed
            ? _dataStatements(
              union,
              isMap: !_layout.isPolymorphicUnion(union),
              isNullable: events.nullables.isNotEmpty,
            )
            : decode(events.other) ??
                "throw FormatException('No data is declared for the event "
                    "\"\$event\".', text);";
    if (arms.isEmpty) return fallback;
    return 'switch (event) { '
        '${[for (final MapEntry(key: decoder, value: names) in arms.entries) 'case ${names.join(' || ')}: $decoder '].join()}'
        'default: $fallback }';
  }

  /// The statements returning the JSON `text` of an event decoded as a [cls].
  String _dataStatements(
    String cls, {
    required bool isMap,
    required bool isNullable,
  }) {
    final cast = isMap ? ' as Map<String, dynamic>' : '';
    return isNullable
        ? 'final Object? e = _jsonData(response, text); '
            'return e == null ? null : $cls.fromJson(e$cast);'
        : 'return $cls.fromJson(_jsonData(response, text)$cast);';
  }

  /// The `return` of the plain method: the data of the twin [twinName], called
  /// when the stream is listened to.
  Code _openStreamStatement(
    String twinName,
    List<Parameter> positional,
    List<Parameter> named,
  ) {
    final token = uniqueName('token', {
      for (final p in [...positional, ...named]) p.name,
    });
    final arguments = [
      for (final p in positional) p.name,
      for (final p in named)
        '${p.name}: ${p.name == 'cancelToken' ? token : p.name}',
    ];
    return Code(
      'return _openStream(cancelToken, ($token) async => '
      '(await $twinName(${arguments.join(', ')},)).data,);',
    );
  }

  /// The private functions reading streams, of those [calls] says the service
  /// uses.
  List<Spec> _buildStreamHelpers(bool Function(String) calls) {
    if (!calls('_openStream')) return const [];
    final dio = dioRef;
    final events = calls('_serverSentEvents');
    final items = calls('_jsonItems');
    final sequence = calls('_jsonSequence');
    return [
      Code('''
/// The stream [open] gives, called once it is listened to.
///
/// The request gets a token of its own, so that cancelling the subscription
/// aborts it at any time without cancelling [cancelToken], which may be shared.
Stream<T> _openStream<T>(
  ${dio('CancelToken')}? cancelToken,
  Future<Stream<T>> Function(${dio('CancelToken')} token) open,
) {
  final token = ${dio('CancelToken')}();
  var isDone = false;
  void cancel([Object? reason]) {
    if (!isDone && !token.isCancelled) token.cancel(reason);
  }

  late final StreamController<T> controller;
  controller = StreamController<T>(
    onListen: () async {
      if (cancelToken != null) {
        if (cancelToken.isCancelled) cancel(cancelToken.cancelError?.error);
        unawaited(cancelToken.whenCancel.then((e) => cancel(e.error)));
      }
      try {
        await controller.addStream(await open(token));
      } catch (error, stackTrace) {
        controller.addError(error, stackTrace);
      }
      isDone = true;
      unawaited(controller.close());
    },
    onCancel: cancel,
  );
  return controller.stream;
}

'''),
      Code('''
/// Reads the body of a rejected response, which is a stream too, for the
/// exception to hold it.
Future<void> _readErrorBody(${dio('DioException')} e) async {
  final response = e.response;
  final body = response?.data;
  if (response == null || body is! ${dio('ResponseBody')}) return;
  try {
    final bytes = BytesBuilder(copy: false);
    await body.stream.forEach(bytes.add);
    response.data = bytes.takeBytes();
  } on ${dio('DioException')} catch (error) {
    // Nor must the HTTP error hide a cancellation.
    if (${dio('CancelToken')}.isCancel(error)) {
      Error.throwWithStackTrace(_apiException(error), error.stackTrace);
    }
  } catch (_) {
    // A body that cannot be read must not hide the HTTP error.
  }
}

'''),
      Code('''
/// The text of the body of [response], as it arrives.
Stream<String> _bodyText(${dio('Response')}<${dio('ResponseBody')}> response) =>
    (response.data?.stream ?? const Stream<List<int>>.empty())
        .cast<List<int>>()
        .handleError((Object error, StackTrace stackTrace) {
          Error.throwWithStackTrace(
            _apiException(
              error is ${dio('DioException')}
                  ? error
                  : ${dio('DioException')}(
                    requestOptions: response.requestOptions,
                    error: error,
                    stackTrace: stackTrace,
                  ),
            ),
            stackTrace,
          );
        })
        .transform(const Utf8Decoder(allowMalformed: true));

'''),
      if (events || items || calls('_bodyLines'))
        Code('''
/// The lines of the body of [response], as they arrive.
Stream<String> _bodyLines(${dio('Response')}<${dio('ResponseBody')}> response) =>
    _bodyText(response).transform(const LineSplitter());

'''),
      if (items)
        Code('''
/// The JSON value of each line of the body of [response].
Stream<dynamic> _jsonItems(${dio('Response')}<${dio('ResponseBody')}> response) =>
    _bodyLines(response)
        .where((line) => line.trim().isNotEmpty)
        .map<dynamic>(
          (line) => _readBody<dynamic>(response, () => jsonDecode(line)),
        );

'''),
      if (sequence)
        Code('''
/// The values of the JSON text sequence (RFC 7464) of [response]: each text
/// follows a record separator and may span several lines.
Stream<dynamic> _jsonSequence(
  ${dio('Response')}<${dio('ResponseBody')}> response,
) {
  var text = '';
  // What is left when a text is over did not decode.
  void flush(EventSink<dynamic> sink) {
    final rest = text;
    text = '';
    if (rest.trim().isEmpty) return;
    try {
      sink.add(
        _readBody<dynamic>(response, () {
          final Object? value = jsonDecode(rest);
          if ((value == null || value is num || value is bool) &&
              rest == rest.trimRight()) {
            throw FormatException('The value may be cut short.', rest);
          }
          return value;
        }),
      );
    } catch (error, stackTrace) {
      sink.addError(error, stackTrace);
    }
  }

  // A complete text is delivered without waiting for the next one.
  void endLine(EventSink<dynamic> sink) {
    text += '\\n';
    if (text.trim().isEmpty) {
      text = '';
      return;
    }
    try {
      final Object? value = jsonDecode(text);
      text = '';
      sink.add(value);
    } on FormatException {
      // It goes on in the next line.
    }
  }

  return _bodyText(response).transform(
    StreamTransformer<String, dynamic>.fromHandlers(
      handleData: (chunk, sink) {
        for (final (index, part) in chunk.split('\\u001e').indexed) {
          if (index > 0) flush(sink);
          for (final (index, line) in part.split('\\n').indexed) {
            if (index > 0) endLine(sink);
            text += line;
          }
        }
      },
      handleDone: (sink) {
        flush(sink);
        sink.close();
      },
    ),
  );
}

'''),
      if (calls('_jsonData'))
        Code('''
/// The JSON value of the [text] of an event of [response].
dynamic _jsonData(${dio('Response')}<Object?> response, String text) =>
    _readBody<dynamic>(response, () => jsonDecode(text));

'''),
      if (events)
        Code('''
/// The server-sent events of the body of [response]. An event without `data`
/// is not delivered, nor is one the body ends in the middle of.
Stream<ApiServerSentEvent<T>> _serverSentEvents<T>(
  ${dio('Response')}<${dio('ResponseBody')}> response,
  T Function(String event, String text) decode,
) {
  final data = <String>[];
  var event = '';
  String? id;
  Duration? retry;
  return _bodyLines(response).transform(
    StreamTransformer<String, ApiServerSentEvent<T>>.fromHandlers(
      handleData: (line, sink) {
        if (line.isEmpty) {
          if (data.isNotEmpty) {
            final name = event.isEmpty ? 'message' : event;
            sink.add(
              ApiServerSentEvent<T>(
                rawData: data.join('\\n'),
                decode: (text) => decode(name, text),
                event: name,
                id: id,
                retry: retry,
              ),
            );
            retry = null;
          }
          data.clear();
          event = '';
          return;
        }
        final colon = line.indexOf(':');
        final field = colon < 0 ? line : line.substring(0, colon);
        var value = colon < 0 ? '' : line.substring(colon + 1);
        if (value.startsWith(' ')) value = value.substring(1);
        // A comment has an empty field name.
        switch (field) {
          case 'data':
            data.add(value);
          case 'event':
            event = value;
          case 'id' when !value.contains('\\u0000'):
            id = value;
          case 'retry' when RegExp(r'^[0-9]+\$').hasMatch(value):
            retry = Duration(milliseconds: int.parse(value));
        }
      },
    ),
  );
}

'''),
    ];
  }
}

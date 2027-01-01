import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:code_builder/code_builder.dart';

import '../date_time_converter.dart';
import '../layout/model_layout.dart';
import '../layout/one_of_plan.dart';
import '../model/all_of_flattening.dart';
import '../model/media_type.dart';
import '../model/schema_object.dart';
import '../model/spec_document.dart';
import '../name_registry/keyword_escaper.dart';
import '../name_registry/name_converter.dart';
import '../name_registry/name_registry.dart';
import '../name_registry/service_names.dart';
import '../name_registry/unique_names.dart';
import '../parser/operation_naming.dart';
import 'code_builder_emitter.dart';
import 'code_builder_helpers.dart';
import 'const_default.dart';
import 'dio_prefix.dart';
import 'form_body.dart';
import 'parameter_serialization.dart';
import 'strong_scalars.dart';

part 'service_exceptions.dart';
part 'service_links.dart';
part 'service_responses.dart';
part 'service_streams.dart';

/// Converts [SpecDocument.operations] (grouped by tag) into a map of
/// filename → Dart source for one [{Tag}Api] class per tag.
///
/// Key format: `'services/<snake_case_tag>_api.dart'`
///
/// Usage:
/// ```dart
/// final generator = ServiceGenerator(registry, layout);
/// final files = generator.generate(document);
/// ```
final class ServiceGenerator {
  final NameRegistry _registry;

  /// Optional warning sink for no-2xx operations,
  /// non-200 2xx fallbacks, untyped request bodies and responses, form
  /// encodings that cannot be honoured.
  /// Callers should route this to `log.warning` in the builder context.
  final void Function(String)? onWarning;

  /// How `DateTime` properties of a `multipart/form-data` body are written,
  /// matching the `toJson()` of the models.
  final DateTimeConverter _dateTimeConverter;

  /// The (escaped) class name of the client: no service may take it.
  final String _clientClassName;

  static const _getLikeMethods = {'get', 'head', 'options'};
  static const _deleteLikeMethods = {'delete'};
  static const _namedDioMethods = {
    'get',
    'post',
    'put',
    'patch',
    'delete',
    'head',
  };

  /// Where each model is declared, and which unions are polymorphic. Built
  /// once per document by the caller, like [NameRegistry].
  final ModelLayout _layout;

  final StrongScalars _scalars;

  late final _constDefaults = ConstDefaults(
    registry: _registry,
    scalars: _scalars,
    isNullable: _layout.isNullable,
  );

  /// The names of the server variable enums, which no exception or headers
  /// class takes.
  final Set<String> serverEnumNames;

  ServiceGenerator(
    this._registry,
    this._layout, {
    this.onWarning,
    DateTimeConverter dateTimeConverter = DateTimeConverter.iso8601,
    String clientClassName = 'ApiClient',
    StrongScalars? strongScalars,
    this.serverEnumNames = const {},
  }) : _dateTimeConverter = dateTimeConverter,
       _clientClassName = clientClassName,
       _scalars = strongScalars ?? StrongScalars();

  /// Generates one Dart source file per tag in [document].
  ///
  /// Operations are grouped by first tag (or 'Default' for untagged ops).
  /// Tags and methods within each file are sorted alphabetically (D2).
  ///
  /// Returns `Map<String, String>` where keys are `'services/<tag>_api.dart'`
  /// and values are Dart source strings.
  Map<String, String> generate(SpecDocument document) {
    // Group operations by effective tag: tags[0] or 'Default'
    final tagGroups = <String, List<OperationItem>>{};
    for (final op in document.operations) {
      final tag = op.tags.isEmpty ? 'Default' : op.tags[0];
      tagGroups.putIfAbsent(tag, () => []).add(op);
    }

    // Sort tag names alphabetically
    final sortedTags = tagGroups.keys.toList()..sort();

    // Operations whose primary response is a non-200 2xx. Collected per
    // generate() call — this class is const-constructed and immutable, so the
    // accumulator is a local threaded through the builders — and reported as a
    // single aggregated warning instead of one line per operation.
    final non200Primary = <String>[];
    // Same for operations whose primary response is not JSON, and is returned
    // as text or bytes.
    final untypedPrimary = <String>[];

    _warnDuplicateOperationIds(document);

    final services = ServiceNames.forDocument(document, _clientClassName);
    // Named across all services, which the barrel exports together, after the
    // models and services, so that none of those is renamed. The exceptions
    // go first: a headers class is what yields to one.
    final allOps = [for (final tag in sortedTags) ...tagGroups[tag]!];
    final taken = {
      ...kReservedClassNames,
      ..._registry.dartClassNames,
      ...services.classNames,
      ...serverEnumNames,
      _clientClassName,
      'UuidValue',
      'Decimal',
    };
    final errors = _planErrors(allOps, taken);
    final responses = _planResponses(allOps, taken);
    final linkTargets = _linkTargets(tagGroups, services);
    final result = <String, String>{};
    for (final tag in sortedTags) {
      final ops = tagGroups[tag]!;
      final service = services.of(tag);
      result[service.fileName] = _emitServiceFile(
        service.className,
        ops,
        errors,
        responses,
        linkTargets,
        non200Primary,
        untypedPrimary,
      );
    }

    if (non200Primary.isNotEmpty) {
      onWarning?.call(
        '${non200Primary.length} operation(s) use a non-200 2xx response as '
        'the primary response: ${non200Primary.join(', ')}.',
      );
    }
    if (untypedPrimary.isNotEmpty) {
      onWarning?.call(
        '${untypedPrimary.length} operation(s) have a primary response that is '
        'not JSON, returned undecoded: ${untypedPrimary.join(', ')}.',
      );
    }
    return result;
  }

  // ---------------------------------------------------------------------------
  // Library builder
  // ---------------------------------------------------------------------------

  String _emitServiceFile(
    String className,
    List<OperationItem> ops,
    Map<String, _Errors> errors,
    Map<String, _Responses> responses,
    _LinkTargets linkTargets,
    List<String> non200Primary,
    List<String> untypedPrimary,
  ) {
    final methodOps = [for (final op in ops) ..._methodVariants(op)];
    final bodyPlans = {for (final op in methodOps) op: _planBody(op)};
    final imports = [
      '../api_exception.dart',
      '../api_response.dart',
      if (methodOps.any(
        (op) => _streamOf(op)?.format == StreamFormat.serverSentEvents,
      ))
        '../api_server_sent_event.dart',
      ..._collectModelImports(methodOps, bodyPlans, errors, responses),
    ]..sort();
    final dartImports = {
      if (bodyPlans.values.any((p) => p.needsJsonEncode) ||
          ops.any(
            (op) => op.parameters.any(
              (p) =>
                  _isJsonParam(p) ||
                  _isQuerystringForm(p) ||
                  _isUntypedQuerystringForm(p),
            ),
          ))
        'dart:convert',
      if (ops.any(
        (op) =>
            _streamOf(op) == null &&
            _selectPrimary2xx(op) != null &&
            _successResponses(op).any((r) => _kindOf(r) == _ResponseKind.bytes),
      ))
        'dart:typed_data',
    };

    // Sort ops alphabetically by derived method name
    final methodNames = _allocateMethodNames(methodOps);
    final sortedOps =
        methodOps.toList()
          ..sort((a, b) => methodNames[a]!.compareTo(methodNames[b]!));

    final library = Library((lib) {
      for (final imp in dartImports.toList()..sort()) {
        lib.directives.add(Directive.import(imp));
      }
      lib.directives.add(dioImportDirective());
      for (final imp in imports) {
        lib.directives.add(Directive.import(imp));
      }

      lib.body.add(
        Class((c) {
          c.name = className;
          c.fields.add(
            Field((f) {
              f.name = '_dio';
              f.type = refer(dioRef('Dio'));
              f.modifier = FieldModifier.final$;
            }),
          );
          c.constructors.add(
            Constructor((ctor) {
              ctor.constant = true;
              ctor.requiredParameters.add(
                Parameter((p) {
                  p.name = '_dio';
                  p.toThis = true;
                }),
              );
            }),
          );

          final twinNames = _allocateTwinNames(sortedOps, methodNames);
          for (final op in sortedOps) {
            c.methods.addAll(
              _buildMethods(
                op,
                methodNames[op]!,
                twinNames[op]!,
                bodyPlans[op]!,
                errors[op.baseName]!,
                responses[op.baseName]!,
                linkTargets,
                non200Primary,
                untypedPrimary,
              ),
            );
          }
        }),
      );
      lib.body.addAll(_buildResponseDeclarations(sortedOps, responses));
      lib.body.addAll(_buildExceptionDeclarations(sortedOps, errors));
    });
    final plain = emitLibrary(library);
    // The helpers are read from the code that calls them.
    bool calls(String name) =>
        RegExp('(?<![\\w\$])$name(<[^()]*>)?\\(').hasMatch(plain);
    final jsonBody = calls('_jsonBody') || calls('_errorJson');
    final textBody = calls('_textBody');
    final complete = library.rebuild(
      (lib) =>
          lib.body
            ..addAll(_buildHelpers(jsonBody, textBody))
            ..addAll(_buildResponseHelpers(calls))
            ..addAll(_buildStreamHelpers(calls)),
    );
    // `dart:convert` goes first: the imports after it are replaced below.
    if (jsonBody || textBody) dartImports.add('dart:convert');
    if (methodOps.any((op) => _streamOf(op) != null)) {
      dartImports.addAll(['dart:async', 'dart:convert', 'dart:typed_data']);
    }
    final withImports = complete.rebuild((lib) {
      final dartCount = lib.directives.build().where(
        (d) => d.url.startsWith('dart:'),
      );
      final directives = lib.directives.build().skip(dartCount.length).toList();
      lib.directives
        ..clear()
        ..addAll([
          for (final imp in dartImports.toList()..sort()) Directive.import(imp),
          ...directives,
        ]);
    });
    final source = emitLibrary(withImports);
    // Which strong types a method names depends on how each value is encoded,
    // so their packages are read from the code rather than from the schemas.
    final strongImports = _scalars.importsIn(source);
    final needsIntFromJson = source.contains('_intFromJson(');
    final needsWithoutNulls = source.contains('_withoutNulls');
    if (strongImports.isEmpty && !needsIntFromJson && !needsWithoutNulls) {
      return source;
    }
    return emitLibrary(
      withImports.rebuild((lib) {
        final packages = {
          kDioImport: dioImportDirective(),
          for (final imp in strongImports) imp: Directive.import(imp),
        };
        final sorted = packages.keys.toList()..sort();
        lib.directives.replaceRange(
          dartImports.length,
          dartImports.length + 1,
          [for (final imp in sorted) packages[imp]!],
        );
        if (needsIntFromJson) lib.body.add(intFromJsonMethod());
        if (needsWithoutNulls) lib.body.add(withoutNullsMethod());
      }),
    );
  }

  // ---------------------------------------------------------------------------
  // Import collection
  // ---------------------------------------------------------------------------

  Set<String> _collectModelImports(
    List<OperationItem> ops,
    Map<OperationItem, _BodyPlan> bodyPlans,
    Map<String, _Errors> errors,
    Map<String, _Responses> responses,
  ) {
    final importSet = <String>{};

    for (final op in ops) {
      // Response body, error body and header type imports
      final plan = responses[op.baseName]!;
      for (final response in [
        // A streamed body is the only one its method decodes.
        if (_selectPrimary2xx(op) != null && _streamOf(op) == null)
          ..._successResponses(op),
        if (!_isHead(op))
          for (final error in errors[op.baseName]!.responses) error.response,
      ]) {
        // A null-only schema has no generated model: there is nothing to
        // decode.
        if (_kindOf(response) == _ResponseKind.json) {
          _addSingleSchemaImport(
            response.schema!,
            op,
            response: response,
            importSet: importSet,
          );
        }
      }
      if (_streamOf(op) != null) {
        final primary = _selectPrimary2xx(op)!;
        _addSingleSchemaImport(
          primary.schema!,
          op,
          response: primary,
          importSet: importSet,
        );
        if (primary.stream!.events != null) {
          // Any other branch is declared along with the union.
          for (final branch
              in _eventBranches(primary).values.whereType<ReusedRefBranch>()) {
            if (_modelImport(branch.specName) case final import?) {
              importSet.add(import);
            }
          }
        }
      }
      for (final header in plan.headers) {
        if (header.model case final model?) {
          if (_modelImport(model) case final import?) importSet.add(import);
        }
      }

      // Request body imports: only for a body typed with its schema.
      final bodySchema = op.requestBody?.schema;
      if (bodySchema != null && bodyPlans[op]!.isTyped) {
        _addSingleSchemaImport(bodySchema, op, importSet: importSet);
      }

      // Parameter imports (enum/object/allOf types used in path/query/header/cookie params)
      for (final param in op.parameters.map(_supportedContent)) {
        _addParamSchemaImport(param.schema, importSet);
      }
    }

    return importSet;
  }

  /// Adds an import for a parameter schema if it resolves to a named generated type.
  ///
  /// Handles anonymous allOf wrappers (OpenAPI 3.0 nullable pattern) by
  /// inspecting the first schema in the list.
  void _addParamSchemaImport(SchemaObject schema, Set<String> importSet) {
    final effective = _effectiveSchema(schema);
    if (effective is ArraySchema) {
      _addParamSchemaImport(effective.items, importSet);
    }
    if (effective.name == null) return;
    // PrimitiveSchema aliases (e.g. LocalDate → String) have no generated model file.
    if (effective is PrimitiveSchema) return;
    final import = _modelImport(effective.name!);
    if (import != null) importSet.add(import);
  }

  /// Import path for the file declaring [specName], or null when the schema
  /// has no generated model file.
  ///
  /// The file comes from [ModelLayout]: a `oneOf` branch is declared in its
  /// wrapper's library, not in a file named after itself.
  String? _modelImport(String specName) {
    try {
      _registry.dartClassName(specName);
    } on StateError {
      return null;
    }
    final file = _layout.fileFor(specName);
    if (file.isEmpty) return null;
    return '../models/$file';
  }

  /// Adds the import of [schema], the body of [response] or, without one, of
  /// the request.
  void _addSingleSchemaImport(
    SchemaObject schema,
    OperationItem op, {
    ResponseObject? response,
    required Set<String> importSet,
    bool isNested = false,
  }) {
    if (aliasTarget(schema) case final ArraySchema array) {
      // Recurse into array items
      _addSingleSchemaImport(
        array.items,
        op,
        response: response,
        importSet: importSet,
        isNested: true,
      );
      return;
    }
    if (_responseMap(schema) case final SchemaObject value
        when response != null) {
      _addSingleSchemaImport(
        value,
        op,
        response: response,
        importSet: importSet,
        isNested: true,
      );
      return;
    }
    // A scalar is typed with its Dart type (`num`, not the `Score` typedef),
    // so its component's file is not needed.
    if (_scalarOf(schema) != null ||
        isUntypedSchema(schema) ||
        schema is NullSchema) {
      return;
    }

    final String specName;
    if (schema.name != null) {
      specName = schema.name!;
    } else if (isNested) {
      // An unnamed item or map value has no model of its own.
      return;
    } else {
      // Inline schema: look up computed name
      final base = _methodBaseName(op);
      specName =
          response == null
              ? '$base${op.requestBody?.suffix ?? ''}Request'
              : '$base${responseModelSuffix(response)}';
    }

    final import = _modelImport(specName);
    if (import != null) importSet.add(import);
  }

  // ---------------------------------------------------------------------------
  // Method builder
  // ---------------------------------------------------------------------------

  /// The method of [op], its `WithResponse` twin and the private method both
  /// send the request with.
  List<Method> _buildMethods(
    OperationItem op,
    String methodName,
    String twinName,
    _BodyPlan body,
    _Errors errors,
    _Responses responses,
    _LinkTargets linkTargets,
    List<String> non200Primary,
    List<String> untypedPrimary,
  ) {
    final parameters = [
      for (final p in op.parameters)
        _supportedContent(p, operation: _opLabel(op)),
    ];
    final pathParams = parameters.where((p) => p.location == 'path').toList();
    final queryParams =
        parameters
            .where((p) => p.location == 'query' || p.location == 'querystring')
            .toList();
    final headerParams =
        parameters.where((p) => p.location == 'header').toList();
    final cookieParams =
        parameters.where((p) => p.location == 'cookie').toList();

    for (final warning in body.warnings) {
      onWarning?.call('Operation "${_opLabel(op)}": $warning');
    }

    final returnType = _resolveReturnType(
      op,
      // The method of the operation itself is the one reported.
      op.responseSuffix.isEmpty ? non200Primary : [],
      untypedPrimary,
    );
    final responseKind = _responseKind(op);
    final stream = _streamOf(op);
    final success = _successPlan(op, returnType);
    final plain = success.asking(responseKind);
    // The two methods send their own `responseType` when those differ, so that
    // the other responses of the twin change nothing for the plain one.
    final plainResponseType = _responseTypeOf(plain);
    final twinResponseType = _responseTypeOf(success);
    final names = _parameterNames(op, parameters);
    final orderedPathParams = _extractPathParamOrder(op.path, pathParams);
    final hasBody = body.type != null;
    final bodyRequired = body.required;
    final bodyType = body.type;
    final verbLower = op.method.toLowerCase();
    final emitSendProgress =
        verbLower != 'get' &&
        verbLower != 'head' &&
        verbLower != 'delete' &&
        verbLower != 'options';
    final emitReceiveProgress = verbLower != 'head' && verbLower != 'delete';

    final positional = <Parameter>[];
    final named = <Parameter>[];
    // Positional required params: path params first, then required body
    for (final p in orderedPathParams) {
      final dartName = names[p]!;
      final type = _schemaParamType(p.schema, required: true);
      positional.add(
        Parameter((param) {
          param.name = dartName;
          param.type = refer(type);
          _annotate(param, p);
        }),
      );
    }
    if (hasBody && bodyRequired && bodyType != null) {
      positional.add(
        Parameter((param) {
          param.name = 'body';
          param.type = refer(bodyType);
        }),
      );
    }

    // Named params: required query params first, then optional query params
    for (final p in queryParams) {
      final dartName = names[p]!;
      final type = _schemaParamType(p.schema, required: p.isAlwaysSent);
      named.add(
        Parameter((param) {
          param.name = dartName;
          param.type = refer(type);
          param.named = true;
          param.required = p.required;
          _annotate(param, p);
        }),
      );
    }
    // Header and cookie params
    for (final p in [...headerParams, ...cookieParams]) {
      final dartName = names[p]!;
      named.add(
        Parameter((param) {
          param.name = dartName;
          param.type = refer(
            _schemaParamType(p.schema, required: p.isAlwaysSent),
          );
          param.named = true;
          param.required = p.required;
          _annotate(param, p);
        }),
      );
    }
    // Optional body
    if (hasBody && !bodyRequired && bodyType != null) {
      named.add(
        Parameter((param) {
          param.name = 'body';
          param.type = refer('$bodyType?');
          param.named = true;
        }),
      );
    }
    // Content type of an untyped body
    if (body.contentTypeParam case final contentTypeParam?) {
      named.add(
        Parameter((param) {
          param.name = contentTypeParam;
          param.type = refer('String');
          param.named = true;
          if (body.contentTypeDefault case final value?) {
            param.defaultTo = Code(dartStringLiteral(value));
          } else {
            param.required = true;
          }
        }),
      );
    }
    // Dio override params
    named.add(
      Parameter((p) {
        p.name = 'cancelToken';
        p.type = refer('${dioRef('CancelToken')}?');
        p.named = true;
      }),
    );
    named.add(
      Parameter((p) {
        p.name = 'headers';
        p.type = refer('Map<String, dynamic>?');
        p.named = true;
      }),
    );
    named.add(
      Parameter((p) {
        p.name = 'extra';
        p.type = refer('Map<String, dynamic>?');
        p.named = true;
      }),
    );
    named.add(
      Parameter((p) {
        p.name = 'validateStatus';
        p.type = refer('${dioRef('ValidateStatus')}?');
        p.named = true;
      }),
    );
    if (stream != null) {
      named.add(
        Parameter((p) {
          p.name = 'receiveTimeout';
          p.type = refer('Duration?');
          p.named = true;
          p.defaultTo = const Code('Duration.zero');
        }),
      );
    }
    if (emitSendProgress) {
      named.add(
        Parameter((p) {
          p.name = 'onSendProgress';
          p.type = refer('${dioRef('ProgressCallback')}?');
          p.named = true;
        }),
      );
    }
    if (emitReceiveProgress) {
      named.add(
        Parameter((p) {
          p.name = 'onReceiveProgress';
          p.type = refer('${dioRef('ProgressCallback')}?');
          p.named = true;
        }),
      );
    }

    final docs = <String>[];
    {
      // Dartdoc
      final docTitle =
          op.summary ??
          op.operationId ??
          '${op.method.toUpperCase()} ${op.path}';
      docs.addAll(docLines(docTitle));
      if (op.requestBody case RequestBodyObject(
        :final suffix,
        :final mediaType?,
      ) when suffix.isNotEmpty) {
        docs.add('///');
        docs.addAll(docLines('Sends the request body as `$mediaType`.'));
      }
      if (op.description != null && op.description != op.summary) {
        docs.add('///');
        docs.addAll(docLines(op.description!));
      }
      final paramsWithDesc =
          [...pathParams, ...queryParams, ...headerParams, ...cookieParams]
              .where((p) => p.description != null && p.description!.isNotEmpty)
              .toList();
      if (paramsWithDesc.isNotEmpty) {
        docs.add('///');
        docs.add('/// Parameters:');
        for (final p in paramsWithDesc) {
          docs.addAll(docLines('- [${names[p]}] ${p.description}'));
        }
      }
      final responseDoc = switch (responseKind) {
        _ResponseKind.text =>
          'Returns the `${_selectPrimary2xx(op)!.mediaType}` '
              'response body as text.',
        _ResponseKind.bytes =>
          'Returns the `${_selectPrimary2xx(op)!.mediaType}` '
              'response body as raw bytes.',
        _ => null,
      };
      for (final paragraph in [
        ...body.docs,
        if (stream != null) ..._streamDocs(op, stream),
        if (responseDoc != null) responseDoc,
        if (cookieParams.isNotEmpty)
          'Cookie parameters are sent in the `Cookie` header. Browsers do not '
              'let scripts set it, so they are not sent on Flutter web.',
      ]) {
        docs.add('///');
        for (final line in _wrapDoc(paragraph)) {
          docs.add('/// $line');
        }
      }
      docs.addAll(_linkDocs(op, linkTargets));
      docs.add('///');
      docs.addAll(_throwsDocs(errors));
    }

    Method public(String name, String returns, List<Code> statements) =>
        Method((m) {
          if (op.deprecated) {
            m.annotations.add(
              deprecatedAnnotation(op.description, summary: op.summary),
            );
          }
          m.docs.addAll(docs);
          m.name = name;
          m.returns = refer(returns);
          m.modifier = MethodModifier.async;
          m.requiredParameters.addAll(positional);
          m.optionalParameters.addAll(named);
          m.body = Block.of(statements);
        });

    final requestName = '_${methodName}Request';
    Expression responseTypeValue(String? type) =>
        type == null
            ? literalNull
            : refer(dioRef('ResponseType')).property(type);
    final responseTypeParam =
        plainResponseType == twinResponseType
            ? null
            : uniqueName('responseType', {
              for (final p in [...positional, ...named]) p.name,
            });
    Expression call(String? responseType) =>
        refer(requestName)
            .call(
              [for (final p in positional) refer(p.name)],
              {
                for (final p in named) p.name: refer(p.name),
                if (responseTypeParam != null)
                  responseTypeParam: responseTypeValue(responseType),
              },
            )
            .awaited;

    final twin =
        public(twinName, 'Future<${_wrapperType(success, responses)}>', [
          declareFinal('response').assign(call(twinResponseType)).statement,
          if (stream != null)
            _streamStatement(stream, returnType, success, responses)
          else
            ..._buildTwinStatements(success, responses),
        ]);
    return [
      if (stream != null)
        public(methodName, success.dataType, [
          _openStreamStatement(twinName, positional, named),
        ]).rebuild((m) => m.modifier = null)
      else
        public(methodName, returnType.futureType, [
          if (returnType.isVoid)
            call(plainResponseType).statement
          else ...[
            declareFinal('response').assign(call(plainResponseType)).statement,
            ..._buildDecodeStatements(
              success.primary!,
              plain,
              type: returnType,
            ),
          ],
        ]),
      twin.rebuild(
        (m) => m.docs.insertAll(docs.indexOf('///'), [
          '///',
          '/// Like [$methodName], with the status code and the response headers.',
        ]),
      ),
      Method((m) {
        m.docs.add('/// Sends the request of [$methodName] and [$twinName].');
        m.name = requestName;
        m.returns = refer('Future<${dioRef('Response')}<${success.dioType}>>');
        m.modifier = MethodModifier.async;
        m.requiredParameters.addAll([
          for (final p in positional)
            Parameter((b) {
              b.name = p.name;
              b.type = p.type;
            }),
        ]);
        m.optionalParameters.addAll([
          for (final p in named)
            Parameter((b) {
              b.name = p.name;
              b.type = p.type;
              b.named = true;
              b.required = true;
            }),
          if (responseTypeParam != null)
            Parameter((b) {
              b.name = responseTypeParam;
              b.type = refer('${dioRef('ResponseType')}?');
              b.named = true;
              b.required = true;
            }),
        ]);
        m.body = _buildRequestBody(
          op,
          pathParams: pathParams,
          queryParams: queryParams,
          headerParams: headerParams,
          cookieParams: cookieParams,
          names: names,
          success: success,
          errors: errors,
          responseType: switch ((responseTypeParam, plainResponseType)) {
            (final param?, _) => refer(param),
            (_, final type?) => responseTypeValue(type),
            _ => null,
          },
          body: body,
        );
      }),
    ];
  }

  /// Adds to the argument of [p] what the spec says of its value: that it is
  /// deprecated, and the default an optional one sends unless given `null`.
  void _annotate(ParameterBuilder param, ParameterObject p) {
    if (p.deprecated) {
      param.annotations.add(
        deprecatedAnnotation(p.description, summary: p.deprecationReason),
      );
    }
    if (!p.required && p.location != 'querystring') {
      if (_constDefaults.ofParameter(p.schema, p.defaultValue)
          case final value?) {
        param.defaultTo = Code(value);
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Request method body builder
  // ---------------------------------------------------------------------------

  Block _buildRequestBody(
    OperationItem op, {
    required List<ParameterObject> pathParams,
    required List<ParameterObject> queryParams,
    required List<ParameterObject> headerParams,
    required List<ParameterObject> cookieParams,
    required _ParameterNames names,
    required _SuccessPlan success,
    required _Errors errors,
    required Expression? responseType,
    required _BodyPlan body,
  }) {
    final method = op.method.toLowerCase();
    return Block.of([
      ..._buildCookieStatements(cookieParams, names),
      ..._buildHeaderStatements(
        headerParams,
        names,
        hasCookies: cookieParams.isNotEmpty,
      ),
      ..._buildReservedQueryStatements(queryParams, names),
      ..._buildQueryStatements(
        queryParams.where((p) => !_isReserved(p)).toList(),
        names,
      ),
      ..._buildMergedSpreadStatements(queryParams, names),
      for (final statement in body.statements) Code(statement),
      ..._buildDioCallStatements(
        op,
        pathParams: pathParams,
        queryParams: queryParams,
        hasSpecHeaders: headerParams.isNotEmpty || cookieParams.isNotEmpty,
        names: names,
        method: method,
        isGetLike: _getLikeMethods.contains(method),
        isDeleteLike: _deleteLikeMethods.contains(method),
        success: success,
        responseType: responseType,
        errorBuilder: errors.responses.isEmpty ? null : errors.builderName,
        body: body,
      ),
    ]);
  }

  /// The statements collecting, in `specCookies`, the `cookie` parameters as
  /// `form` style pairs; [_buildHeaderStatements] joins them in one header.
  List<Code> _buildCookieStatements(
    List<ParameterObject> cookieParams,
    _ParameterNames names,
  ) {
    if (cookieParams.isEmpty) return const [];
    return [
      const Code('final specCookies = <String>[];'),
      for (final p in cookieParams)
        if (p.isAlwaysSent)
          Code(_pairStatement(p, names, cookie: true))
        else
          Code(
            'if (${names[p]!} != null) '
            '{ ${_pairStatement(p, names, cookie: true)} }',
          ),
    ];
  }

  List<Code> _buildHeaderStatements(
    List<ParameterObject> headerParams,
    _ParameterNames names, {
    required bool hasCookies,
  }) {
    if (headerParams.isEmpty && !hasCookies) return const [];
    final requiredH = headerParams.where((p) => p.isAlwaysSent).toList();
    final optionalH = headerParams.where((p) => !p.isAlwaysSent).toList();
    return [
      declareFinal('specHeaders')
          .assign(
            literalMap(
              {for (final p in requiredH) p.name: _headerValueExpr(p, names)},
              refer('String'),
              refer('dynamic'),
            ),
          )
          .statement,
      if (hasCookies)
        const Code(
          'if (specCookies.isNotEmpty) '
          "{ specHeaders['Cookie'] = specCookies.join('; '); }",
        ),
      for (final p in optionalH)
        ifStatement(
          refer(names[p]!).notEqualTo(literalNull),
          then: Block.of([
            refer('specHeaders')
                .index(literalString(p.name))
                .assign(_headerValueExpr(p, names))
                .statement,
          ]),
        ),
      ifStatement(
        refer('headers').notEqualTo(literalNull),
        then: Block.of([
          refer(
            'specHeaders',
          ).property('addAll').call([refer('headers')]).statement,
        ]),
      ),
    ];
  }

  /// Whether [p] is an inline `allOf` whose fields become query keys of their
  /// own (an exploded `form` object).
  bool _isMergedSpread(ParameterObject p) {
    final schema = p.schema;
    if (p.location != 'query' ||
        p.contentMediaType != null ||
        schema is! AllOfSchema ||
        !schema.isParameterModel) {
      return false;
    }
    final style = ParameterSerialization.resolve(p, ParameterValueKind.object);
    return style.style == ParameterStyle.form && style.explode;
  }

  /// The statements adding the fields of the [_isMergedSpread] parameters.
  ///
  /// They run after every other query statement and only add keys that are not
  /// there yet, so a field contributed by a later `allOf` member gives way to
  /// a parameter of the same name. The bracketed keys that Dio derives from a
  /// nested map are not compared, as for any other object parameter.
  List<Code> _buildMergedSpreadStatements(
    List<ParameterObject> queryParams,
    _ParameterNames names,
  ) {
    final unsent = [
      'e.value != null',
      if (queryParams.any((p) => !_isReserved(p)))
        '!queryParameters.containsKey(e.key)',
      if (queryParams.any(_isReserved))
        '!reservedQuery.any((pair) => '
            "Uri.decodeQueryComponent(pair.split('=').first) == e.key)",
    ].join(' && ');
    final statements = <Code>[];
    for (final p in queryParams.where(_isMergedSpread)) {
      // Only for its warnings: [_isMergedSpread] has checked the result.
      ParameterSerialization.resolve(
        p,
        ParameterValueKind.object,
        onWarning: onWarning,
      );
      final dart = names[p]!;
      final guard = p.isAlwaysSent ? '' : 'if ($dart != null) ';
      final add =
          p.allowReserved
              ? "reservedQuery.add(Uri.encodeQueryComponent(e.key) + '=' + "
                  "${_reserved('e.value.toString()')});"
              : 'queryParameters[e.key] = e.value;';
      statements.add(
        Code(
          '$guard{ for (final e in ${_entriesText(dart, p.schema)}) { '
          'if ($unsent) { $add } } }',
        ),
      );
    }
    return statements;
  }

  List<Code> _buildQueryStatements(
    List<ParameterObject> queryParams,
    _ParameterNames names,
  ) {
    if (queryParams.isEmpty) return const [];
    final entries = [
      for (final p in queryParams)
        if (!_isMergedSpread(p)) (p, _queryEntry(p, names)),
    ];
    return [
      declareFinal('queryParameters')
          .assign(
            literalMap(
              {
                for (final (p, entry) in entries)
                  if (p.isAlwaysSent && entry.value != null)
                    p.name: entry.value!,
              },
              refer('String'),
              refer('dynamic'),
            ),
          )
          .statement,
      for (final (p, entry) in entries)
        if (!p.isAlwaysSent || entry.value == null)
          if (p.isAlwaysSent)
            ..._queryStatement(p, entry)
          else
            ifStatement(
              refer(names[p]!).notEqualTo(literalNull),
              then: Block.of(_queryStatement(p, entry)),
            ),
    ];
  }

  List<Code> _queryStatement(
    ParameterObject p,
    ({Expression? value, Expression? spread}) entry,
  ) => [
    if (entry.value != null)
      refer(
        'queryParameters',
      ).index(literalString(p.name)).assign(entry.value!).statement
    else
      refer(
        'queryParameters',
      ).property('addAll').call([entry.spread!]).statement,
  ];

  /// How [p] reaches `queryParameters`: either as the [value] stored under its
  /// own name, or as a [spread] map whose entries become top-level keys (an
  /// exploded `form` object).
  ///
  /// This is where `style` and `explode` apply. Dio writes a list through the
  /// [ListFormat] of a `ListParam` and a nested map with brackets, which gives
  /// every style of the specification except the exploded object.
  ({Expression? value, Expression? spread}) _queryEntry(
    ParameterObject p,
    _ParameterNames names,
  ) {
    // A `content` parameter is one encoded value, whatever its style.
    if (_isJsonParam(p)) {
      return (value: _jsonParamExpr(p, names), spread: null);
    }
    // `in: querystring` is the whole query string, not a named value.
    if (p.location != 'query') {
      return (value: _qpValueExpr(p, names), spread: null);
    }

    final kind = _parameterKind(p.schema);
    final serialization = ParameterSerialization.resolve(
      p,
      kind,
      onWarning: onWarning,
    );
    final dart = refer(names[p]!);
    switch (kind) {
      case ParameterValueKind.primitive:
        final value = _qpValueExpr(p, names);
        final union = _structuredUnion(p.schema);
        if (union == null) {
          return (
            value:
                _layout.jsonMayHoldNull(p.schema)
                    ? refer('_withoutNulls').call([value])
                    : value,
            spread: null,
          );
        }
        // A list or a map given to the union is sent as its branch would be.
        final shapes = unionShapes(union);
        final list = _asArray(p);
        final object = _asObject(p);
        final items =
            shapes.list
                ? _queryEntry(
                  list,
                  Map.identity()..[list] = _presentItems('v'),
                ).value
                : null;
        final fields =
            shapes.map
                ? _queryEntry(
                  object,
                  Map.identity()..[object] = _stringKeys('v'),
                )
                : null;
        final name = _emit(literalString(p.name));
        final isSpread = fields?.spread != null;
        String entry(String value) =>
            isSpread ? '<String, dynamic>{$name: $value}' : value;
        final sent = CodeExpression(
          Code(
            _unionSwitch(
              union,
              names[p]!,
              list: (_) => entry(_emit(items!)),
              map: (_) => _emit(fields!.spread ?? fields.value!),
              value: entry,
            ),
          ),
        );
        return isSpread
            ? (value: null, spread: sent)
            : (value: sent, spread: null);
      case ParameterValueKind.array:
        final array = _effectiveSchema(p.schema);
        final converted = _arrayItemsExpr(dart, p.schema, dropNulls: true);
        final items =
            array is ArraySchema && _isNullableItem(array.items)
                ? converted.property('nonNulls').property('toList').call([])
                : converted;
        // Always an explicit format: a bare list follows the `listFormat` of
        // the Dio the client was given.
        final format = switch (serialization.style) {
          _ when serialization.explode => 'multi',
          ParameterStyle.spaceDelimited => 'ssv',
          ParameterStyle.pipeDelimited => 'pipes',
          _ => 'csv',
        };
        return (
          value: refer(
            dioRef('ListParam'),
          ).newInstance([items, refer(dioRef('ListFormat')).property(format)]),
          spread: null,
        );
      case ParameterValueKind.object:
        final entries = CodeExpression(
          Code(_entriesText(_emit(dart), p.schema)),
        );
        final present = CodeExpression(
          Code(
            '{for (final e in ${_emit(entries)}) '
            'if (e.value != null) e.key: e.value}',
          ),
        );
        if (serialization.style == ParameterStyle.deepObject) {
          return (value: present, spread: null);
        }
        if (serialization.explode) return (value: null, spread: present);
        return (
          value: refer(dioRef('ListParam')).newInstance([
            CodeExpression(
              Code(
                '[for (final e in ${_emit(entries)}) '
                'if (e.value != null) ...[e.key, e.value]]',
              ),
            ),
            refer(dioRef('ListFormat')).property('csv'),
          ]),
          spread: null,
        );
    }
  }

  bool _isReserved(ParameterObject p) =>
      p.location == 'querystring' || (p.location == 'query' && p.allowReserved);

  /// The Dart source of a wire value turned into text, for the scalar [dart]
  /// of [schema].
  String _scalarText(String dart, SchemaObject schema) {
    // An untyped value, or an untyped branch of a union, may be a map.
    if (_layout.jsonMayHoldNull(schema)) {
      final value =
          _classlessUnion(schema) == null && _paramNeedsToJson(schema)
              ? '$dart.toJson()'
              : _unionWire(dart, [schema]) ?? dart;
      return '_withoutNulls($value).toString()';
    }
    if (_classlessUnion(schema) case final union?) {
      final wire = _unionWire(dart, [union]);
      return wire == null ? '$dart.toString()' : '($wire).toString()';
    }
    if (_paramNeedsToJson(schema)) return '$dart.toJson().toString()';
    if (_strongText(schema, dart) case final text?) return text;
    if (_pathParamIsString(schema)) return dart;
    if (_paramIsDateTime(schema)) return _dateTimeToWire(dart);
    return '$dart.toString()';
  }

  /// The Dart source of the items of the array parameter [dart], as wire
  /// values with the `null` ones left out.
  String _itemsText(String dart, SchemaObject schema) {
    final items = _emit(_arrayItemsExpr(refer(dart), schema, dropNulls: true));
    final effective = _effectiveSchema(schema);
    final nullable =
        effective is ArraySchema && _isNullableItem(effective.items);
    return nullable ? '$items.nonNulls' : items;
  }

  /// The Dart source of the key/value map of the object parameter [dart].
  ///
  /// Neither a style nor Dio can write a null inside a nested object, so
  /// unless [dropNulls] is false the ones a `toJson()` may hold are removed.
  String _entriesText(
    String dart,
    SchemaObject schema, {
    bool dropNulls = true,
  }) {
    final map = _wireConvert(schema, dart, false, 0) ?? dart;
    return dropNulls && _layout.jsonMayHoldNull(schema)
        ? '(_withoutNulls($map) as Map<String, dynamic>).entries'
        : '$map.entries';
  }

  /// The Dart source of the value of the `path` or `header` parameter [p],
  /// written in the `simple`, `label` or `matrix` style it declares. The
  /// pieces are percent-encoded when [encode] is set (a path); a header value
  /// is written as is.
  String _styledValueText(
    ParameterObject p,
    _ParameterNames names, {
    required bool encode,
  }) {
    if (p.contentMediaType != null) {
      final value =
          _isJsonParam(p)
              ? _emit(_jsonParamExpr(p, names))
              : _scalarText(names[p]!, p.schema);
      return encode ? 'Uri.encodeComponent($value)' : value;
    }
    final kind = _parameterKind(p.schema);
    final serialization = ParameterSerialization.resolve(
      p,
      kind,
      onWarning: onWarning,
    );
    final dart = names[p]!;
    String enc(String e) => encode ? 'Uri.encodeComponent($e)' : e;
    final style = serialization.style;
    final explode = serialization.explode;
    final matrixName = dartStringLiteral(
      ';${encode ? Uri.encodeComponent(p.name) : p.name}',
    );
    String lead(String value, {bool named = true}) => switch (style) {
      ParameterStyle.label => "'.' + $value",
      ParameterStyle.matrix when named =>
        '${dartStringLiteral(';${encode ? Uri.encodeComponent(p.name) : p.name}=')} + $value',
      _ => value,
    };

    String itemsText(String source) {
      final items = '$source.map((e) => ${enc('e.toString()')})';
      if (!explode) return lead("$items.join(',')");
      return switch (style) {
        ParameterStyle.label => "'.' + $items.join('.')",
        ParameterStyle.matrix =>
          "$items.map((e) => $matrixName + '=' + e).join()",
        _ => "$items.join(',')",
      };
    }

    String entriesText(String entries, {String key = 'e.key'}) {
      if (!explode) {
        final pairs =
            '[for (final e in $entries) if (e.value != null) '
            '...[${enc(key)}, ${enc('e.value.toString()')}]]';
        return lead("$pairs.join(',')");
      }
      final pairs =
          '[for (final e in $entries) if (e.value != null) '
          "${enc(key)} + '=' + ${enc('e.value.toString()')}]";
      return switch (style) {
        ParameterStyle.label => "'.' + $pairs.join('.')",
        ParameterStyle.matrix => "$pairs.map((e) => ';' + e).join()",
        _ => "$pairs.join(',')",
      };
    }

    switch (kind) {
      case ParameterValueKind.primitive:
        // A string is written as is, as it always was.
        String scalarText(String scalar) =>
            style == ParameterStyle.simple ? enc(scalar) : lead(enc(scalar));
        if (_structuredUnion(p.schema) case final union?) {
          return _unionSwitch(
            union,
            dart,
            list: (v) => itemsText('$v.nonNulls'),
            map: (v) => entriesText('$v.entries', key: 'e.key.toString()'),
            value: (v) => scalarText('$v.toString()'),
          );
        }
        return scalarText(_scalarText(dart, p.schema));
      case ParameterValueKind.array:
        return itemsText(_itemsText(dart, p.schema));
      case ParameterValueKind.object:
        return entriesText(_entriesText(dart, p.schema));
    }
  }

  /// Keep reserved query characters, escaping '#' so it cannot start a fragment,
  /// '&' so it cannot separate pairs and '+' so it is not read as a space.
  /// Uri also percent-encodes square brackets in the final query.
  String _reserved(String e) =>
      "Uri.encodeFull($e).replaceAll('#', '%23')"
      ".replaceAll('&', '%26').replaceAll('+', '%2B')";

  /// The statements collecting, in `reservedQuery`, the parameters that
  /// declare `allowReserved`: RFC 3986 reserved characters stay as they are
  /// (but see [_reserved]), everything else is percent-encoded.
  List<Code> _buildReservedQueryStatements(
    List<ParameterObject> queryParams,
    _ParameterNames names,
  ) {
    final reserved = queryParams.where(_isReserved).toList();
    if (reserved.isEmpty) return const [];
    return [
      const Code('final reservedQuery = <String>[];'),
      for (final p in reserved.where((p) => !_isMergedSpread(p)))
        if (p.isAlwaysSent)
          Code(_pairStatement(p, names))
        else
          Code(
            'if (${names[p]!} != null) '
            '{ ${_pairStatement(p, names)} }',
          ),
    ];
  }

  /// The statement adding the pairs of [p] to `reservedQuery`, or to
  /// `specCookies` when [cookie] is set. A cookie is percent-encoded as a
  /// whole, so that a value cannot add or break one.
  String _pairStatement(
    ParameterObject p,
    _ParameterNames names, {
    bool cookie = false,
  }) {
    final dart = names[p]!;
    if (p.location == 'querystring') return _querystringStatement(p, names);
    final list = cookie ? 'specCookies' : 'reservedQuery';
    String encode(String e) =>
        cookie ? 'Uri.encodeComponent($e)' : _reserved(e);
    final key = cookie ? p.name : Uri.encodeQueryComponent(p.name);
    final eq = dartStringLiteral('$key=');
    if (p.contentMediaType != null) {
      final value =
          cookie
              ? _presentValueText(p, dart)
              : _styledValueText(p, names, encode: false);
      return '$list.add($eq + ${encode(value)});';
    }
    final kind = _parameterKind(p.schema);
    final serialization = ParameterSerialization.resolve(
      p,
      kind,
      onWarning: onWarning,
    );
    switch (kind) {
      case ParameterValueKind.primitive:
        String scalar(String text) => '$list.add($eq + ${encode(text)});';
        final union = _structuredUnion(p.schema);
        if (union == null) return scalar(_scalarText(dart, p.schema));
        final shapes = unionShapes(union);
        final array = _asArray(p);
        final object = _asObject(p);
        return [
          'switch (${_unionValue(union, dart)}) {',
          if (shapes.list)
            'case final List<Object?> v: '
                '${_pairStatement(array, Map.identity()..[array] = _presentItems('v'), cookie: cookie)}',
          if (shapes.map)
            'case final Map<Object?, Object?> v: '
                '${_pairStatement(object, Map.identity()..[object] = _stringKeys('v'), cookie: cookie)}',
          'case final v: ${scalar('v.toString()')} }',
        ].join(' ');
      case ParameterValueKind.array:
        final items =
            '${_itemsText(dart, p.schema)}.map((e) => ${encode('e.toString()')})';
        if (serialization.explode) {
          return '$list.addAll($items.map((e) => $eq + e));';
        }
        final separator = switch (serialization.style) {
          ParameterStyle.spaceDelimited => '%20',
          ParameterStyle.pipeDelimited => '|',
          _ => ',',
        };
        return '$list.add($eq + '
            "$items.join(${dartStringLiteral(separator)}));";
      case ParameterValueKind.object:
        final entries = _entriesText(dart, p.schema);
        final value = encode('e.value.toString()');
        final name =
            cookie
                ? 'Uri.encodeComponent(e.key)'
                : 'Uri.encodeQueryComponent(e.key)';
        if (serialization.style == ParameterStyle.deepObject) {
          final open = dartStringLiteral('$key[');
          return '$list.addAll([for (final e in $entries) '
              "if (e.value != null) $open + $name + ']=' + $value]);";
        }
        if (serialization.explode) {
          return '$list.addAll([for (final e in $entries) '
              "if (e.value != null) $name + '=' + $value]);";
        }
        return '$list.add($eq + [for (final e in $entries) '
            "if (e.value != null) ...[${encode('e.key')}, $value]].join(','));";
    }
  }

  /// Whether the `querystring` parameter [p] is percent-encoded as a whole.
  bool _isWholeQuerystring(ParameterObject p) {
    final mediaType = p.contentMediaType;
    return p.location == 'querystring' &&
        mediaType != null &&
        classifyMediaType(mediaType) != MediaTypeKind.formUrlEncoded;
  }

  /// Whether the `querystring` parameter [p] is sent as one pair per property.
  bool _isQuerystringForm(ParameterObject p) =>
      p.location == 'querystring' &&
      !_isJsonParam(p) &&
      _parameterKind(p.schema) == ParameterValueKind.object;

  /// Whether [p] is a url-encoded `querystring` of no declared type, whose
  /// value is only known to be a map or a string at run time.
  bool _isUntypedQuerystringForm(ParameterObject p) {
    final mediaType = p.contentMediaType;
    if (p.location != 'querystring' ||
        mediaType == null ||
        classifyMediaType(mediaType) != MediaTypeKind.formUrlEncoded) {
      return false;
    }
    final union = _structuredUnion(p.schema);
    return union != null
        ? unionShapes(union).map
        : _effectiveSchema(p.schema) is AnySchema;
  }

  /// The list of pairs of a url-encoded form made of the map [entries], whose
  /// names are read with [key]. An array repeats its name; an object, also
  /// inside an array, is sent as JSON, the default content type of a complex
  /// form value.
  String _formPairs(String entries, {String key = 'e.key'}) =>
      '[for (final e in $entries) '
      'for (final value in <Object?>[e.value]) '
      'for (final item in value is Iterable ? value : <Object?>[value]) '
      'if (item != null) Uri.encodeQueryComponent($key) + "=" + '
      'Uri.encodeQueryComponent(item is Map ? jsonEncode(item) : '
      'item is DateTime ? item.toIso8601String() : item.toString())]';

  /// The statement adding the `querystring` parameter [p] to `reservedQuery`,
  /// serialized as its media type requires.
  String _querystringStatement(ParameterObject p, _ParameterNames names) {
    final dart = names[p]!;
    if (_isQuerystringForm(p)) {
      return 'reservedQuery.addAll('
          // A nested object is sent as JSON, which can hold a null.
          '${_formPairs(_entriesText(dart, p.schema, dropNulls: false))});';
    }
    final value = _presentValueText(p, dart);
    final mediaType = p.contentMediaType;
    // A url-encoded string already is a query string.
    if (mediaType == null ||
        classifyMediaType(mediaType) == MediaTypeKind.formUrlEncoded) {
      final parts =
          "$value.replaceAll('#', '%23')"
          ".split('&').where((part) => part.isNotEmpty)";
      final union = mediaType == null ? null : _structuredUnion(p.schema);
      if (union != null) {
        final shapes = unionShapes(union);
        final pairs = _formPairs('v.entries', key: 'e.key.toString()');
        return [
          'reservedQuery.addAll('
              'switch (${_unionValue(union, dart, dropNulls: false)}) {',
          if (shapes.map) 'final Map<Object?, Object?> v => $pairs,',
          if (shapes.list)
            'final List<Object?> v => throw ArgumentError.value(v, '
                '${dartStringLiteral(dart)}, '
                "'A list cannot be form encoded.'),",
          '_ => $parts });',
        ].join(' ');
      }
      if (!_isUntypedQuerystringForm(p)) return 'reservedQuery.addAll($parts);';
      final pairs = _formPairs('$dart.entries', key: 'e.key.toString()');
      return 'reservedQuery.addAll($dart is Map ? $pairs : $parts);';
    }
    return 'reservedQuery.add(Uri.encodeComponent($value));';
  }

  /// The text of the `content` parameter [p] held by [dart], for a statement
  /// that runs only when it is not null: it is encoded as a required one.
  String _presentValueText(ParameterObject p, String dart) {
    final present = ParameterObject(
      name: p.name,
      location: p.location,
      required: true,
      schema: p.schema,
      contentMediaType: p.contentMediaType,
    );
    return _styledValueText(
      present,
      Map.identity()..[present] = dart,
      encode: false,
    );
  }

  String _emit(Expression e) => e.accept(DartEmitter()).toString();

  /// The list sent for the array parameter [dart]: its items as wire values,
  /// without the nulls nested in them when [dropNulls] is set.
  Expression _arrayItemsExpr(
    Expression dart,
    SchemaObject schema, {
    bool dropNulls = false,
  }) {
    final effective = _effectiveSchema(schema);
    if (effective is! ArraySchema) return dart;
    var convert = _wireConvert(
      effective.items,
      'e',
      _isNullableItem(effective.items),
      1,
    );
    if (dropNulls && _layout.jsonMayHoldNull(effective.items)) {
      convert = '_withoutNulls(${convert ?? 'e'})';
    }
    if (convert == null) return dart;
    return CodeExpression(Code('${_emit(dart)}.map((e) => $convert).toList()'));
  }

  /// The expression converting the values of [value], an inline map of
  /// [schema] kept as a `Map<String, dynamic>`, or null when it is sent as it
  /// is. An anonymous `allOf` is the map its members describe together.
  String? _mapWire(
    SchemaObject schema,
    String value,
    bool nullable,
    int depth, {
    bool body = false,
  }) {
    // In a parameter, an `allOf` around a named object is typed as its class.
    if (!body && _paramNeedsToJson(schema)) return null;
    final item = 'e$depth';
    final key = 'k$depth';
    final wire = _entryWire(
      [schema],
      key,
      item,
      (schemas) => _unionWire(item, schemas, depth: depth + 1, body: body),
    );
    if (wire == null) return null;
    return '$value${nullable ? '?' : ''}.map(($key, $item) => '
        'MapEntry($key, $wire))';
  }

  /// The expression converting [item], the value under [key] of a map given to
  /// any of [branches], or null when it needs no conversion. [convert] writes
  /// it for the schemas it may have: a declared property has its own, any other
  /// key has the one of `additionalProperties`.
  String? _entryWire(
    Iterable<SchemaObject> branches,
    String key,
    String item,
    String? Function(List<SchemaObject>) convert,
  ) {
    final maps = [
      for (final branch in branches)
        if (_mapMembers(branch) case final members when members.isNotEmpty)
          (
            properties: [for (final member in members) ...member.properties],
            additional: [
              for (final member in members)
                if (member.additionalProperties case final SchemaObject value)
                  value,
            ],
          ),
    ];
    if (maps.isEmpty) return null;
    final additional = [for (final map in maps) ...map.additional];
    // Without a schema for the other keys, they are converted leniently, from
    // the leaves alone: a nested schema converted here as well as under its own
    // key would double the work and the code at every level.
    final others =
        additional.isNotEmpty
            ? additional
            : [
              for (final map in maps)
                for (final property in map.properties)
                  if (_isLeaf(property.schema)) property.schema,
            ];
    final rest = convert(others);
    final names = {
      for (final map in maps)
        for (final property in map.properties) property.specName,
    };
    final cases = <String, String>{};
    for (final name in names) {
      final schemas = [
        for (final map in maps)
          if (map.properties.where((p) => p.specName == name)
              case final declared when declared.isNotEmpty)
            for (final property in declared) property.schema
          else
            ...map.additional,
      ];
      // The very same schemas are converted the same way: `rest` covers them.
      if (_areSame(schemas, others)) continue;
      final wire = convert(schemas);
      if (wire != null && wire != rest) cases[name] = wire;
    }
    if (cases.isEmpty) return rest;
    return [
      'switch ($key) {',
      for (final MapEntry(key: name, value: wire) in cases.entries)
        '${dartStringLiteral(name)} => $wire,',
      '_ => ${rest ?? item} }',
    ].join(' ');
  }

  /// Whether no branch of [schema] is a list or an inline map, so converting it
  /// goes no deeper.
  bool _isLeaf(SchemaObject schema) => _branches([
    schema,
  ]).every((branch) => branch is! ArraySchema && _mapMembers(branch).isEmpty);

  /// Whether [a] and [b] hold the very same schemas, in order.
  bool _areSame(List<SchemaObject> a, List<SchemaObject> b) =>
      a.length == b.length &&
      Iterable<int>.generate(a.length).every((i) => identical(a[i], b[i]));

  /// The expression turning the item [value] of [schema] into its wire value,
  /// or null when it is sent as it is. Nested arrays are converted down to
  /// their items; [depth] names the variable of each level.
  String? _wireConvert(
    SchemaObject schema,
    String value,
    bool nullable,
    int depth,
  ) {
    final effective = _effectiveSchema(schema);
    final dot = nullable ? '?.' : '.';
    if (effective is ArraySchema) {
      final inner = 'e$depth';
      final convert = _wireConvert(
        effective.items,
        inner,
        _isNullableItem(effective.items),
        depth + 1,
      );
      if (convert == null) return null;
      return '$value${dot}map(($inner) => $convert).toList()';
    }
    if (_mapWire(schema, value, nullable, depth) case final wire?) {
      return wire;
    }
    // An item of a union with no class is converted after its runtime type.
    if (_classlessUnion(schema) case final union?) {
      return _unionWire(value, [union], depth: depth);
    }
    if (_strongText(schema, '$value${nullable ? '?' : ''}') case final text?) {
      return text;
    }
    if (_paramIsDateTime(schema)) return '$value${dot}toIso8601String()';
    if (_paramNeedsToJson(schema)) return '$value${dot}toJson()';
    return null;
  }

  /// [schema], when it is a union with no class.
  OneOfSchema? _classlessUnion(SchemaObject schema) {
    final union = _effectiveSchema(schema);
    return union is OneOfSchema && isClasslessValueUnion(union) ? union : null;
  }

  /// [schema], when it is a union whose value may be a list or a map as well as
  /// a scalar, with or without a class: which one is only known at run time.
  OneOfSchema? _structuredUnion(SchemaObject schema) {
    final union = aliasTarget(_effectiveSchema(schema));
    if (union is! OneOfSchema) return null;
    final name = union.name;
    final isValue =
        name == null
            ? isClasslessValueUnion(union)
            : _layout.oneOfPlan.isPolymorphic(name);
    final shapes = unionShapes(union);
    return isValue && (shapes.list || shapes.map) ? union : null;
  }

  /// The JSON value of the local [dart], given to [union], without its nested
  /// nulls unless [dropNulls] is false.
  String _unionValue(OneOfSchema union, String dart, {bool dropNulls = true}) {
    final value =
        union.name == null
            ? _unionWire(dart, [union]) ?? dart
            : '$dart.toJson()';
    return dropNulls && _layout.jsonMayHoldNull(union)
        ? '_withoutNulls($value)'
        : value;
  }

  /// The expression writing the local [dart], given to [union], after the shape
  /// of its JSON value: every location of a parameter goes through here.
  String _unionSwitch(
    OneOfSchema union,
    String dart, {
    required String Function(String) list,
    required String Function(String) map,
    required String Function(String) value,
  }) {
    final shapes = unionShapes(union);
    return [
      'switch (${_unionValue(union, dart)}) {',
      if (shapes.list) 'final List<Object?> v => ${list('v')},',
      if (shapes.map) 'final Map<Object?, Object?> v => ${map('v')},',
      'final v => ${value('v')} }',
    ].join(' ');
  }

  /// [schemas], with the branches of an inline union in its place. A component
  /// that is an `allOf` around an inline schema has a class of its own, which
  /// that schema does not tell: it is kept next to it, as the value may be
  /// either an instance or what the schema describes.
  Iterable<SchemaObject> _branches(Iterable<SchemaObject> schemas) =>
      schemas.expand((schema) {
        final target = _branchTarget(schema);
        return [
          if (!identical(target, schema) &&
              target.name == null &&
              _paramNeedsToJson(schema))
            schema,
          if (target is OneOfSchema && target.name == null)
            ..._branches(target.variants)
          else
            target,
        ];
      });

  /// What [schema] stands for: an anonymous `allOf` that is not a map is the
  /// value of its first member (see [_effectiveSchema]).
  SchemaObject _branchTarget(SchemaObject schema) {
    final target = aliasTarget(schema);
    return target is AllOfSchema && _mapMembers(target).isEmpty
        ? aliasTarget(_effectiveSchema(target))
        : target;
  }

  /// The object schemas describing together a map given to the inline object
  /// [branch]: itself, or the members of an anonymous `allOf`.
  List<ObjectSchema> _mapMembers(SchemaObject branch) {
    Iterable<ObjectSchema> members(SchemaObject schema) => switch (schema) {
      ObjectSchema() => [schema],
      AllOfSchema(:final schemas) => schemas.expand(members),
      _ => const [],
    };
    return branch.name == null ? members(branch).toList() : const [];
  }

  /// The schemas of the values of a map given to the inline object [branch].
  Iterable<SchemaObject> _mapValues(SchemaObject branch) => [
    for (final member in _mapMembers(branch)) ...[
      for (final property in member.properties) property.schema,
      if (member.additionalProperties case final SchemaObject value) value,
    ],
  ];

  /// The one conversion of a value given to a union with no class: the
  /// expression turning the local [value], holding any of [schemas], into its
  /// JSON value by its runtime type, down to the items of its lists and the
  /// values of its maps; null when it already is one.
  ///
  /// A [body] writes its scalars as the models do (`date_time_converter`, a
  /// `number` Decimal as a number), a parameter as text.
  String? _unionWire(
    String value,
    Iterable<SchemaObject> schemas, {
    int depth = 0,
    bool body = false,
  }) {
    if (schemas.isEmpty) return null;
    final branches = _branches(schemas).toList();
    return _once([
      'value',
      value,
      depth,
      body,
      ...branches,
    ], () => _writeUnionWire(value, branches, depth, body));
  }

  /// The expressions already written for a union. Maps of one union share their
  /// nested schemas, which would otherwise be written again for each set of
  /// branches holding them, doubling the work at every level.
  final _written = HashMap<List<Object>, String?>(
    equals:
        (a, b) =>
            a.length == b.length &&
            Iterable<int>.generate(a.length).every((i) => a[i] == b[i]),
    hashCode: Object.hashAll,
  );

  String? _once(List<Object> key, String? Function() write) =>
      _written.containsKey(key) ? _written[key] : _written[key] = write();

  /// [_unionWire] of the [branches] of a union.
  String? _writeUnionWire(
    String value,
    List<SchemaObject> branches,
    int depth,
    bool body,
  ) {
    final items = <SchemaObject>[];
    final arms = <String, String>{};
    var hasClass = false;
    for (final branch in branches) {
      if (isCyclicRef(branch) || _paramNeedsToJson(branch)) {
        hasClass = true;
      } else if (_paramIsDateTime(branch)) {
        // Next to a `date`, which is a DateTime too, the instant is kept.
        arms['DateTime'] =
            body
                ? _scalarWire(branch, value, nullable: false)
                : _dateTimeToWire(value);
      } else if (_strongText(branch, value) case final text?) {
        arms.putIfAbsent(
          _paramBaseType(branch),
          () => body ? _scalarWire(branch, value, nullable: false) : text,
        );
      } else if (branch is ArraySchema) {
        items.add(branch.items);
      }
    }
    final item = 'e$depth';
    if (_unionWire(item, items, depth: depth + 1, body: body)
        case final wire?) {
      arms['List'] = '[for (final $item in $value) $wire]';
    }
    final key = 'k$depth';
    if (_entryWire(
          branches,
          key,
          item,
          (schemas) => _unionWire(item, schemas, depth: depth + 1, body: body),
        )
        case final wire?) {
      arms['Map'] = '$value.map(($key, $item) => MapEntry($key, $wire))';
    }
    if (arms.isEmpty && !hasClass) return null;
    final otherwise =
        hasClass
            ? '($value == null || $value is String || $value is num || '
                '$value is bool || $value is Map || $value is List '
                '? $value : ($value as dynamic).toJson())'
            : value;
    return [
      for (final MapEntry(key: type, value: text) in arms.entries)
        '$value is $type ? $text : ',
      otherwise,
    ].join();
  }

  /// The items of the list [dart] given to a union, without the `null` ones.
  String _presentItems(String dart) => '$dart.nonNulls.toList()';

  /// The map [dart] given to a union, with its keys as names.
  String _stringKeys(String dart) =>
      '$dart.map((k, e) => MapEntry(k.toString(), e))';

  /// [p] as a parameter of the array branch of its union.
  ParameterObject _asArray(ParameterObject p) => _withSchema(
    p,
    // The items are wire values already, without nulls.
    const ArraySchema(items: PrimitiveSchema(primitiveType: 'string')),
  );

  /// [p] as a parameter of the object branch of its union.
  ParameterObject _asObject(ParameterObject p) => _withSchema(
    p,
    // The nulls of the union value are already removed.
    const ObjectSchema(
      properties: [],
      required: [],
      additionalProperties: false,
    ),
  );

  ParameterObject _withSchema(ParameterObject p, SchemaObject schema) =>
      ParameterObject(
        name: p.name,
        location: p.location,
        required: p.required,
        isNullable: p.isNullable,
        schema: schema,
        style: p.style,
        explode: p.explode,
        allowReserved: p.allowReserved,
      );

  ParameterValueKind _parameterKind(SchemaObject schema) {
    final effective = _effectiveSchema(schema);
    if (isUntypedSchema(schema) ||
        isUntypedSchema(effective) ||
        isClasslessValueUnion(effective)) {
      return ParameterValueKind.primitive;
    }
    return switch (effective) {
      ArraySchema() => ParameterValueKind.array,
      // A union with a non-object branch serializes to any JSON value
      // (`toJson()` returns Object?): it is one value, not a map of fields.
      OneOfSchema(:final name?) when _layout.oneOfPlan.isPolymorphic(name) =>
        ParameterValueKind.primitive,
      // A one-member allOf wrapping an enum or a union (a `$ref` with
      // `nullable` beside it) is generated as that member, so it is sent as
      // the member. Any other allOf keeps its own class and stays an object.
      final AllOfSchema wrapper when _wrappedMember(wrapper) != null =>
        _parameterKind(_wrappedMember(wrapper)!),
      ObjectSchema() ||
      AllOfSchema() ||
      OneOfSchema() => ParameterValueKind.object,
      _ => ParameterValueKind.primitive,
    };
  }

  /// The enum or union that [schema] only wraps, through any chain of
  /// one-member `allOf` (a `$ref` with `nullable` beside it), or `null` when
  /// [schema] is a composition with a class of its own.
  SchemaObject? _wrappedMember(AllOfSchema schema) {
    if (schema.schemas.length != 1) return null;
    return switch (schema.schemas.single) {
      final EnumSchema member => member,
      final OneOfSchema member => member,
      final AllOfSchema inner => _wrappedMember(inner),
      _ => null,
    };
  }

  List<Code> _buildDioCallStatements(
    OperationItem op, {
    required List<ParameterObject> pathParams,
    required List<ParameterObject> queryParams,
    required bool hasSpecHeaders,
    required _ParameterNames names,
    required String method,
    required bool isGetLike,
    required bool isDeleteLike,
    required _SuccessPlan success,
    required String? errorBuilder,
    required Expression? responseType,
    required _BodyPlan body,
  }) {
    final hasBody = body.type != null;
    if (hasBody && isGetLike) {
      onWarning?.call(
        'Operation "${op.operationId ?? "${op.method} ${op.path}"}" is '
        '${op.method.toUpperCase()} but declares a requestBody. '
        'The body will not be sent (HTTP semantics). Use POST/PUT/PATCH instead.',
      );
    }

    final dioMethod = _dioMethodName(method);
    final needsMethodOption = !_namedDioMethods.contains(method);
    final supportsOnSendProgress = !isGetLike && !isDeleteLike;
    final supportsOnReceiveProgress = method != 'head' && !isDeleteLike;

    final namedArgs = <String, Expression>{};
    if (!isGetLike && body.data != null) {
      namedArgs['data'] = body.data!;
    }
    final hasReservedQuery = queryParams.any(_isReserved);
    final hasOrdinaryQuery = queryParams.any((p) => !_isReserved(p));
    if (hasReservedQuery || hasOrdinaryQuery) {
      namedArgs['queryParameters'] = refer('queryParameters');
    }
    namedArgs['options'] = _buildOptionsExpr(
      method,
      hasSpecHeaders,
      needsMethodOption,
      contentType: isGetLike ? null : body.contentType,
      security: op.security,
      responseType: responseType,
      accept: _streamOf(op) == null ? null : _selectPrimary2xx(op)!.mediaType,
    );
    namedArgs['cancelToken'] = refer('cancelToken');
    if (supportsOnSendProgress) {
      namedArgs['onSendProgress'] = refer('onSendProgress');
    }
    if (supportsOnReceiveProgress) {
      namedArgs['onReceiveProgress'] = refer('onReceiveProgress');
    }

    final pathExpr = _requestPath(op, pathParams, names);
    final reservedStatements = <Code>[
      if (hasReservedQuery) ...[
        if (!hasOrdinaryQuery)
          const Code('final queryParameters = <String, dynamic>{};'),
        // An empty multi list overrides a Dio default without emitting a pair.
        // Each name is encoded, so the first '=' is the name/value separator.
        // A querystring sent as one value has no names.
        if (!queryParams.where(_isReserved).every(_isWholeQuerystring))
          Code(
            "for (final pair in reservedQuery) { "
            "final key = Uri.decodeQueryComponent(pair.split('=').first); "
            "queryParameters.putIfAbsent(key, () => const "
            "${dioRef('ListParam')}(<String>[], ${dioRef('ListFormat')}.multi)); }",
          ),
        Code('var requestPath = $pathExpr;'),
        // Let Dio resolve and clean the path before appending the raw query.
        // An absolute path bypasses Dio's relative URL cleanup on dispatch.
        Code(
          "if (reservedQuery.isNotEmpty) { "
          "if (reservedQuery.any((pair) => pair.contains('//')) && "
          "!requestPath.startsWith(RegExp(r'https?:')) && "
          "_dio.options.baseUrl.startsWith(RegExp(r'https?:'))) { "
          "requestPath = ${dioRef('RequestOptions')}(path: requestPath, "
          "baseUrl: _dio.options.baseUrl).uri.toString(); } "
          "requestPath += (requestPath.contains('?') ? '&' : '?') + "
          "reservedQuery.join('&'); }",
        ),
      ],
    ];
    final dioCall =
        refer('_dio')
            .property(dioMethod)
            .call(
              [
                CodeExpression(
                  Code(hasReservedQuery ? 'requestPath' : pathExpr),
                ),
              ],
              namedArgs,
              [refer(success.dioType)],
            )
            .awaited;

    final mapped =
        errorBuilder == null
            ? '_apiException(e)'
            : '_apiException(e, $errorBuilder)';
    return [
      ...reservedStatements,
      const Code('try {'),
      dioCall.returned.statement,
      Code('} on ${dioRef('DioException')} catch (e) {'),
      if (_streamOf(op) != null) const Code('await _readErrorBody(e);'),
      Code('Error.throwWithStackTrace($mapped, e.stackTrace);'),
      const Code('}'),
    ];
  }

  /// The statements decoding the local `data`, already read from [source],
  /// and returning what [wrap] makes of the value.
  List<Code> _buildResponseStatements(
    _ReturnType returnType, {
    required bool isUndecoded,
    required Expression source,
    required Expression Function(Expression) wrap,
  }) {
    Code returns(Expression value) => wrap(value).returned.statement;
    // An untyped response is whatever the server sent, `null` included.
    final isList = returnType.isList;
    if (!isList && returnType.decodedClass == 'Object?') {
      return [returns(source)];
    }
    final isMap = returnType.isMap;
    if (isUndecoded) {
      return [
        declareFinal('data').assign(source).statement,
        ifStatement(
          refer('data').equalTo(literalNull),
          then: Block.of([
            refer('StateError')
                .call([
                  literalString('Expected a response body but received null.'),
                ])
                .thrown
                .statement,
          ]),
        ),
        returns(refer('data')),
      ];
    }

    final innerType = isMap ? null : returnType.decodedClass;
    final scalar = returnType.scalar;

    final errorMsg =
        isList
            ? 'Expected JSON list response body but received null.'
            : isMap
            ? 'Expected JSON map response body but received null.'
            : 'Expected JSON response body but received null.';

    // A union with an untyped branch decodes a `null` body as that branch.
    if (!isList &&
        _layout.unionAdmitsNull(returnType.decodedClass) &&
        !returnType.isNullable) {
      return [
        returns(refer(innerType!).property('fromJson').call([source])),
      ];
    }

    return [
      declareFinal('data').assign(source).statement,
      ifStatement(
        refer('data').equalTo(literalNull),
        then: Block.of([
          if (returnType.isNullable)
            returns(literalNull)
          else
            refer(
              'StateError',
            ).call([literalString(errorMsg)]).thrown.statement,
        ]),
      ),
      // Untyped items: whatever the server sent, `null` included.
      if (isList && innerType == 'Object?')
        returns(refer('data'))
      else if (isList && innerType != null)
        returns(
          refer('data')
              .property('map')
              .call([
                Method((m) {
                  m.lambda = true;
                  m.requiredParameters.add(Parameter((p) => p.name = 'e'));
                  m.body = Code(returnType.itemDecoder!);
                }).closure,
              ])
              .property('toList')
              .call([]),
        )
      else if (returnType.decoder case final decoder?)
        returns(CodeExpression(Code(decoder)))
      else if (isMap)
        returns(
          refer('Map<String, dynamic>').property('from').call([refer('data')]),
        )
      else if (scalar != null)
        returns(CodeExpression(Code(_scalarFromJson(scalar, 'data'))))
      else if (innerType != null)
        returns(refer(innerType).property('fromJson').call([refer('data')])),
    ];
  }

  // ---------------------------------------------------------------------------
  // Expression builders
  // ---------------------------------------------------------------------------

  Expression _buildOptionsExpr(
    String method,
    bool hasSpecHeaders,
    bool needsMethodOption, {
    Expression? contentType,
    Expression? responseType,
    String? accept,
    List<SecurityRequirement> security = const [],
  }) => refer(dioRef('Options')).call([], {
    if (needsMethodOption) 'method': literalString(method.toUpperCase()),
    if (contentType != null) 'contentType': contentType,
    if (responseType != null) 'responseType': responseType,
    // A server may stream only when asked to; the caller's headers still win.
    if (accept != null) ...{
      'receiveTimeout': refer('receiveTimeout'),
      'headers': CodeExpression(
        Code(
          "<String, dynamic>{'Accept': ${dartStringLiteral(accept)}, "
          '...${hasSpecHeaders ? 'specHeaders' : '?headers'}}',
        ),
      ),
    } else
      'headers': hasSpecHeaders ? refer('specHeaders') : refer('headers'),
    'extra': _buildExtraExpr(security),
    'validateStatus': refer('validateStatus'),
  });

  /// The `extra` of a request. The security requirements of the operation are
  /// written under `security` for the auth interceptors to read (see
  /// `AggregatorGenerator`); the caller's `extra` is merged last, so it can
  /// still override them.
  Expression _buildExtraExpr(List<SecurityRequirement> security) {
    // An empty requirement list is still written: it replaces a `security`
    // entry the caller's BaseOptions may carry into every request.
    const quote = dartStringLiteral;
    final requirements = [
      for (final requirement in security)
        '{${[for (final MapEntry(:key, :value) in requirement.schemes.entries) '${quote(key)}: <String>[${value.map(quote).join(', ')}]'].join(', ')}}',
    ];
    return CodeExpression(
      Code(
        "{'security': const <Map<String, List<String>>>[${requirements.join(', ')}], "
        '...?extra}',
      ),
    );
  }

  /// The data of an untyped JSON body. A `String` is a JSON string value, so
  /// it is encoded (`"on"`, not `on`); bytes and streams, and a body left out,
  /// are handed to Dio as they are.
  Expression _untypedJsonBodyExpr() =>
      CodeExpression(const Code('body is String ? jsonEncode(body) : body'));

  /// The data of a JSON body that is a single scalar (`type: integer`, a
  /// string, ...): it has no `toJson`, so it is encoded as a JSON value. A
  /// `DateTime` is sent as its ISO-8601 string.
  Expression _scalarJsonBodyExpr(SchemaObject schema, bool bodyRequired) {
    final strong =
        schema is PrimitiveSchema
            ? _scalars.toJson(schema.primitiveType, schema.format, 'body')
            : null;
    final value =
        strong ??
        (_paramBaseType(schema) == 'DateTime'
            ? 'body.toIso8601String()'
            : schema is EnumSchema && schema.name != null
            ? 'body.toJson()'
            : 'body');
    return CodeExpression(
      Code(
        bodyRequired
            ? 'jsonEncode($value)'
            : 'body == null ? null : jsonEncode($value)',
      ),
    );
  }

  /// Whether the JSON body [schema] is a scalar or a list of scalars (see
  /// [_scalarOf]): a value with no class and no `toJson`. A list of strong
  /// scalars (`UuidValue`, `Decimal`) keeps the wire-array encoding instead,
  /// which Dio converts item by item.
  bool _isScalarJson(SchemaObject schema) =>
      _scalarOf(schema) != null ||
      (schema is ArraySchema &&
          _scalarOf(schema.items) != null &&
          !_isStrongSchema(schema.items));

  /// The JSON value of the scalar (or list of scalars) [schema] held by
  /// [name]: a strong scalar is written with its converter, a `DateTime`
  /// becomes its wire form, anything else is unchanged.
  /// [nullable] is whether [name] may be null.
  String _scalarWire(
    SchemaObject schema,
    String name, {
    required bool nullable,
  }) {
    String dateTime(String access) =>
        _dateTimeConverter == DateTimeConverter.timestamp
            ? '${access}millisecondsSinceEpoch'
            : '${access}toIso8601String()';
    bool isDateTime(PrimitiveSchema? s) =>
        s != null && s.primitiveType == 'string' && s.format == 'date-time';
    if (schema is ArraySchema) {
      final scalar = _scalarOf(schema.items);
      if (scalar == null) return name;
      final nullableItem = _isNullableItem(schema.items);
      final wire = _scalarWire(scalar, 'e', nullable: nullableItem);
      if (wire == 'e') return name;
      final list = nullable ? '$name?' : name;
      return '$list.map((e) => $wire).toList()';
    }
    final scalar = _scalarOf(schema);
    if (scalar != null &&
        _scalars.isStrong(scalar.primitiveType, scalar.format)) {
      // [isStrong] was just checked, so the converter is there; a null body
      // is sent as a JSON null, like the nullable items of a wire array.
      final encoded =
          _scalars.toJson(scalar.primitiveType, scalar.format, name)!;
      return nullable ? '$name == null ? null : $encoded' : encoded;
    }
    if (!isDateTime(scalar)) return name;
    return dateTime(nullable ? '$name?.' : '$name.');
  }

  Expression _buildBodyExpr(String bodyType, bool bodyRequired) {
    final needsToJson =
        bodyType != 'Map<String, dynamic>' && !bodyType.startsWith('List<');
    if (!needsToJson) return refer('body');
    return bodyRequired
        ? refer('body').property('toJson').call([])
        : refer('body').nullSafeProperty('toJson').call([]);
  }

  /// Whether [p] is described by a JSON `content` instead of a `schema`.
  bool _isJsonParam(ParameterObject p) =>
      p.contentMediaType != null &&
      classifyMediaType(p.contentMediaType!) == MediaTypeKind.json;

  /// [p] as the generator can send it: a `content` parameter whose media type
  /// is neither JSON nor a text value is reported (when [operation] is given)
  /// and typed as the `String` it was before.
  ParameterObject _supportedContent(ParameterObject p, {String? operation}) {
    final mediaType = p.contentMediaType;
    if (mediaType == null || _isJsonParam(p)) return p;
    if (p.location == 'querystring' &&
        classifyMediaType(mediaType) == MediaTypeKind.formUrlEncoded) {
      // A root array has no field names for form encoding. A union keeps its
      // type for its other branches, and rejects a list at run time.
      final schema = aliasTarget(p.schema);
      if (schema is! ArraySchema && schema is! OneOfSchema) return p;
      final shapes = unionShapes(schema);
      if (!shapes.list) return p;
      if (shapes.map || shapes.scalar) {
        if (operation != null) {
          onWarning?.call(
            'Operation "$operation": parameter "${p.name}" is described by '
            '"content" of type "$mediaType", which cannot hold the array '
            'branch of its union; a list given to it throws an ArgumentError.',
          );
        }
        return p;
      }
    }
    if (classifyMediaType(mediaType) == MediaTypeKind.text &&
        (_effectiveSchema(p.schema) is PrimitiveSchema ||
            (_classlessUnion(p.schema) != null &&
                _structuredUnion(p.schema) == null))) {
      return p;
    }
    if (operation != null) {
      onWarning?.call(
        'Operation "$operation": parameter "${p.name}" is described by '
        '"content" of type "$mediaType", which is not supported; it is sent '
        'as a String.',
      );
    }
    return ParameterObject(
      name: p.name,
      location: p.location,
      description: p.description,
      required: p.required,
      isNullable: p.isNullable,
      deprecated: p.deprecated,
      deprecationReason: p.deprecationReason,
      // Only a String one is a constant of the new type.
      defaultValue: p.defaultValue,
      schema: const PrimitiveSchema(primitiveType: 'string'),
      contentMediaType: p.contentMediaType,
      allowReserved: p.allowReserved,
      style: p.style,
      explode: p.explode,
    );
  }

  /// The value of the JSON `content` parameter [p], as encoded JSON text.
  Expression _jsonParamExpr(ParameterObject p, _ParameterNames names) {
    final dart = refer(names[p]!);
    if (_hasJsonNumberDecimal(p.schema)) {
      // `jsonEncode` cannot write a Decimal as a JSON number without rounding
      // it, so the text is built around the digits of its `toString()`.
      // An optional parameter is only read once it is known not to be null.
      return CodeExpression(Code(_jsonText(p.schema, names[p]!, false, 1)));
    }
    final value =
        _effectiveSchema(p.schema) is ArraySchema
            ? _arrayItemsExpr(dart, p.schema)
            : _qpValueExpr(p, names);
    return refer('jsonEncode').call([value]);
  }

  /// Whether [schema] is an inline map: a `Map<String, dynamic>`, not a class.
  bool _isInlineMap(SchemaObject schema) =>
      !_paramNeedsToJson(schema) &&
      _mapMembers(_branchTarget(schema)).isNotEmpty;

  /// Whether [schema] is a `type: number` Decimal, or an array, an inline map
  /// or a union with no class holding any.
  bool _hasJsonNumberDecimal(SchemaObject schema) => switch (_effectiveSchema(
    schema,
  )) {
    _ when _isInlineMap(schema) => _mapValues(
      _branchTarget(schema),
    ).any(_hasJsonNumberDecimal),
    ArraySchema(:final items) => _hasJsonNumberDecimal(items),
    final OneOfSchema union when isClasslessValueUnion(union) => _branches([
      union,
    ]).any(_hasJsonNumberDecimal),
    PrimitiveSchema(:final primitiveType, :final format) =>
      primitiveType == 'number' &&
          format == 'decimal' &&
          _scalars.isStrong(primitiveType, format),
    _ => false,
  };

  /// The expression writing [value], of [schema], as JSON text, with every
  /// `type: number` Decimal as a JSON number.
  String _jsonText(
    SchemaObject schema,
    String value,
    bool nullable,
    int depth,
  ) {
    final effective = _effectiveSchema(schema);
    final String text;
    if (!_hasJsonNumberDecimal(schema)) {
      final convert = _wireConvert(schema, value, false, depth);
      text = 'jsonEncode(${convert ?? value})';
    } else if (effective is ArraySchema) {
      final inner = 'e$depth';
      final item = _jsonText(
        effective.items,
        inner,
        _isNullableItem(effective.items),
        depth + 1,
      );
      text = "'[' + $value.map(($inner) => $item).join(',') + ']'";
    } else if (_isInlineMap(schema)) {
      text = _mapJsonText(value, [_branchTarget(schema)], depth);
    } else if (effective is OneOfSchema) {
      text = '(${_unionJsonText(value, [schema], depth)})';
    } else {
      text = '$value.toString()';
    }
    return nullable ? "($value == null ? 'null' : $text)" : text;
  }

  /// [_unionWire] as JSON text, for [schemas] with a `type: number` Decimal.
  String _unionJsonText(
    String value,
    Iterable<SchemaObject> schemas,
    int depth,
  ) {
    final branches = _branches(schemas).toList();
    return _once([
      'json',
      value,
      depth,
      ...branches,
    ], () => _writeUnionJsonText(value, branches, depth))!;
  }

  /// [_unionJsonText] of the [branches] of a union.
  String _writeUnionJsonText(
    String value,
    List<SchemaObject> branches,
    int depth,
  ) {
    final items = [
      for (final branch in branches)
        if (branch is ArraySchema) branch.items,
    ];
    final values = branches.expand(_mapValues).toList();
    final item = 'e$depth';
    return [
      for (final branch in branches)
        if (branch is PrimitiveSchema && _hasJsonNumberDecimal(branch))
          '$value is ${_paramBaseType(branch)} ? $value.toString() : ',
      if (items.any(_hasJsonNumberDecimal))
        "$value is List ? '[' + $value.map(($item) => "
            "${_unionJsonText(item, items, depth + 1)}).join(',') + ']' : ",
      if (values.any(_hasJsonNumberDecimal))
        '$value is Map ? ${_mapJsonText(value, branches, depth)} : ',
      'jsonEncode(${_unionWire(value, branches, depth: depth) ?? value})',
    ].join();
  }

  /// The map [value], given to any of [branches], as JSON text.
  String _mapJsonText(
    String value,
    Iterable<SchemaObject> branches,
    int depth,
  ) {
    final item = 'e$depth';
    final key = 'k$depth';
    final entry = _entryWire(
      branches,
      key,
      item,
      (schemas) => _unionJsonText(item, schemas, depth + 1),
    );
    return "'{' + $value.map(($key, $item) => MapEntry($key, "
        "jsonEncode($key.toString()) + ':' + ($entry)))"
        ".values.join(',') + '}'";
  }

  Expression _headerValueExpr(ParameterObject p, _ParameterNames names) {
    if (_isJsonParam(p)) return _jsonParamExpr(p, names);
    // A text content header typed as a DateTime would otherwise reach the
    // transport as a DateTime, which it writes as an HTTP date.
    if (p.contentMediaType != null &&
        (_paramIsDateTime(p.schema) || _paramIsDate(p.schema))) {
      return _qpValueExpr(p, names);
    }
    if (p.contentMediaType != null) {
      return _classlessUnion(p.schema) == null
          ? refer(names[p]!)
          : CodeExpression(Code(_scalarText(names[p]!, p.schema)));
    }
    return CodeExpression(Code(_styledValueText(p, names, encode: false)));
  }

  Expression _qpValueExpr(ParameterObject p, _ParameterNames names) {
    final dart = names[p]!;
    if (_classlessUnion(p.schema) case final union?) {
      if (_unionWire(dart, [union]) case final wire?) {
        return CodeExpression(Code('($wire)'));
      }
    }
    // An optional parameter is only read once it is known not to be null.
    if (_mapWire(p.schema, dart, false, 0) case final wire?) {
      return CodeExpression(Code(wire));
    }
    // Dio stringifies query values with toString(), which for a DateTime emits
    // "2026-08-18 10:00:00.000" instead of an ISO-8601 instant.
    if (_effectiveSchema(p.schema) case PrimitiveSchema(
      :final primitiveType,
      :final format,
    ) when _scalars.isStrong(primitiveType, format)) {
      // `dart?` makes the whole chain null-aware for an optional parameter.
      return CodeExpression(
        Code(
          _scalars.text(
            primitiveType,
            format,
            p.isAlwaysSent ? dart : '$dart?',
          )!,
        ),
      );
    }
    if (_paramIsDateTime(p.schema)) {
      return p.isAlwaysSent
          ? refer(dart).property('toIso8601String').call([])
          : refer(dart).nullSafeProperty('toIso8601String').call([]);
    }
    final needsJson = _paramNeedsToJson(p.schema);
    if (!needsJson) return refer(dart);
    return p.isAlwaysSent
        ? refer(dart).property('toJson').call([])
        : refer(dart).nullSafeProperty('toJson').call([]);
  }

  // ---------------------------------------------------------------------------
  // Return type resolution
  // ---------------------------------------------------------------------------

  // Sort remaining 2xx keys so selection is deterministic regardless of
  // insertion order in the parsed spec map. `default` covers the codes not
  // declared, so it is the success response only when no 2xx one is. A HEAD
  // response never has a body, so there `default` leaves nothing to decode.
  ResponseObject? _selectPrimary2xx(OperationItem op) {
    final responses = op.responses;
    return responses['200'] ??
        responses['201'] ??
        (responses.entries.where((e) => e.key.startsWith('2')).toList()
              ..sort((a, b) => a.key.compareTo(b.key)))
            .firstOrNull
            ?.value ??
        (op.method.toLowerCase() == 'head' ? null : responses['default']);
  }

  /// Resolves the Dart return type of [op], recording into [non200Primary] the
  /// operations whose primary 2xx response is not `200`, and into
  /// [untypedPrimary] those whose primary response is not JSON.
  ///
  /// Picking e.g. `201` when it is the only declared success response is
  /// correct behaviour, so it is not worth a warning per operation; the caller
  /// emits a single aggregated line at the end of [generate]. The same goes
  /// for a download returned as bytes.
  _ReturnType _resolveReturnType(
    OperationItem op,
    List<String> non200Primary,
    List<String> untypedPrimary,
  ) {
    final primary = _selectPrimary2xx(op);
    if (primary == null) {
      if (op.responses.containsKey('default')) return _ReturnType.void$;
      onWarning?.call(
        'Operation "${op.operationId ?? "${op.method} ${op.path}"}" has no 2xx '
        'or default response — returning Future<void>.',
      );
      return _ReturnType.void$;
    }
    if (primary.statusCode != '200' && primary.statusCode.startsWith('2')) {
      non200Primary.add(
        '${op.operationId ?? "${op.method} ${op.path}"} (${primary.statusCode})',
      );
    }
    switch (_responseKind(op)) {
      case _ResponseKind.none:
        if (primary.kind != null && primary.schema is! NullSchema) {
          onWarning?.call(
            'Operation "${_opLabel(op)}": the ${primary.statusCode} response is '
            '"${primary.mediaType}" without a schema — returning Future<void>.',
          );
        }
      case _ResponseKind.text:
        untypedPrimary.add('${_opLabel(op)} (${primary.mediaType} → String)');
      case _ResponseKind.bytes:
        untypedPrimary.add(
          '${_opLabel(op)} (${primary.mediaType} → Uint8List)',
        );
      case _ResponseKind.json:
      case _ResponseKind.stream:
    }
    _warnStreams(op, primary);
    return _streamOf(op) == null
        ? _returnTypeOf(op, primary)
        : _jsonReturnType(primary.schema!, op, responseModelSuffix(primary));
  }

  /// How the generated method decodes the primary 2xx response of [op].
  _ResponseKind _responseKind(OperationItem op) =>
      _streamOf(op) != null
          ? _ResponseKind.stream
          : _kindOf(_selectPrimary2xx(op));

  _ResponseKind _kindOf(ResponseObject? response) => switch (response?.kind) {
    null => _ResponseKind.none,
    // A body that can only be `null` (`{type: 'null'}`, inline or as a
    // component) carries nothing to decode.
    MediaTypeKind.json =>
      response!.schema == null || response.schema is NullSchema
          ? _ResponseKind.none
          : _ResponseKind.json,
    MediaTypeKind.text => _ResponseKind.text,
    _ => _ResponseKind.bytes,
  };

  /// The Dart type of the body of [response].
  _ReturnType _returnTypeOf(OperationItem op, ResponseObject response) =>
      switch (_kindOf(response)) {
        _ResponseKind.none => _ReturnType.void$,
        _ResponseKind.text => const _ReturnType.single('String'),
        _ResponseKind.bytes => const _ReturnType.single('Uint8List'),
        _ResponseKind.json => _jsonReturnType(
          response.schema!,
          op,
          responseModelSuffix(response),
        ),
        // Only the primary body of an operation is streamed.
        _ResponseKind.stream => throw StateError('A stream has no body type.'),
      };

  /// The return type of an operation whose primary response is the JSON
  /// [schema].
  ///
  /// A nullable body (`anyOf: [X, {type: 'null'}]`, 3.0's `nullable: true`) is
  /// `Future<X?>`, and a nullable item `List<X?>`, whether the schema is a
  /// component or inline. A body with no generated class is a JSON map.
  _ReturnType _jsonReturnType(
    SchemaObject schema,
    OperationItem op,
    String modelSuffix,
  ) {
    // An untyped schema is whatever the server sent, `null` included.
    if (isUntypedSchema(schema)) return const _ReturnType.single('Object?');
    if (aliasTarget(schema) case final ArraySchema array) {
      final item = _responseItem(array.items, 'e', 0);
      return _ReturnType.list(
        item.type,
        isNullable: _layout.isNullable(schema),
        itemDecoder: item.decoder,
      );
    }
    if (_responseMap(schema) != null) {
      final map = _responseItem(schema, 'data', 0, guardNull: false);
      return _ReturnType.single(
        map.type,
        isNullable: _layout.isNullable(schema),
        decoder: map.decoder,
      );
    }
    // An enum arrives as its wire value, not as an object.
    if (aliasTarget(schema) case final EnumSchema target) {
      final wire = _enumFromWire(target, 'data');
      final cls = _enumClassOf(
        schema,
        target,
        '${_methodBaseName(op)}$modelSuffix',
      );
      return _ReturnType.single(
        cls ?? wire.type,
        isNullable: _layout.isNullable(schema),
        decoder:
            cls == null
                ? wire.decoder
                : '$cls.fromJson(${_enumArgument(cls, target, 'data', wire.decoder)})',
        isJsonValue: true,
      );
    }
    // A primitive (inline, a typedef component, or a nullable `$ref` to one)
    // has no class: it is decoded as its Dart type.
    final scalar = _jsonScalarOf(schema);
    if (scalar != null) {
      return _ReturnType.single(
        _paramBaseType(scalar),
        isNullable: _layout.isNullable(schema),
        scalar: scalar,
      );
    }
    // Named component schema, or an inline one: looked up by computed name.
    final cls =
        schema.name != null
            ? _classOf(schema)
            : _classOf(schema, '${_methodBaseName(op)}$modelSuffix');
    return _ReturnType.single(
      cls ?? 'Map<String, dynamic>',
      isNullable: schema.isNullable,
    );
  }

  /// Resolve the item type and conversion together at every list depth.
  ({String type, String decoder}) _responseItem(
    SchemaObject schema,
    String value,
    int depth, {
    bool guardNull = true,
    bool inMap = false,
  }) {
    final target = aliasTarget(schema);
    if (isUntypedSchema(schema) || isClasslessValueUnion(target)) {
      return (type: 'Object?', decoder: value);
    }
    if (target is NullSchema) return (type: 'Null', decoder: '$value as Null');
    if (_layout.cyclicArrayRefNullability(schema) case final nullable?) {
      return nullable || _isNullableItem(schema)
          ? (type: 'List<dynamic>?', decoder: '$value as List<dynamic>?')
          : (type: 'List<dynamic>', decoder: '$value as List<dynamic>');
    }
    final String type;
    final String decoder;
    if (target is ArraySchema) {
      final variable = 'e$depth';
      final child = _responseItem(
        target.items,
        variable,
        depth + 1,
        inMap: inMap,
      );
      type = 'List<${child.type}>';
      decoder =
          '($value as List<dynamic>).map(($variable) => ${child.decoder}).toList()';
    } else if (_responseMap(schema) case final valueSchema?) {
      final variable = 'v$depth';
      final child = _responseItem(
        valueSchema,
        variable,
        depth + 1,
        inMap: true,
      );
      type = 'Map<String, ${child.type}>';
      decoder =
          'Map<String, dynamic>.from($value as Map)'
          '.map<String, ${child.type}>((k, $variable) => MapEntry(k, ${child.decoder}))';
    } else if (_jsonScalarOf(schema) case final scalar?) {
      // Map values follow the rules of the models' inline maps.
      final strong =
          _scalars.fromJson(scalar.primitiveType, scalar.format, value) != null;
      if (inMap && !strong && scalar.primitiveType == 'integer') {
        type = 'int';
        decoder = '_intFromJson($value)';
      } else if (inMap && !strong && _isUnformattedNumber(scalar)) {
        type = 'num';
        decoder = '$value as num';
      } else {
        type = _paramBaseType(scalar);
        decoder = _scalarFromJson(scalar, value);
      }
    } else if (target is EnumSchema) {
      // An enum decodes from its wire value; one with no class is that value.
      var wire = _enumFromWire(target, value);
      final cls = _enumClassOf(schema, target);
      if (inMap && target.enumType == 'integer') {
        wire = (type: 'int', decoder: '_intFromJson($value)');
      } else if (inMap && cls == null && target.enumType == 'number') {
        wire = (type: 'num', decoder: '$value as num');
      }
      type = cls ?? wire.type;
      decoder =
          cls == null
              ? wire.decoder
              : '$cls.fromJson(${_enumArgument(cls, target, value, wire.decoder)})';
    } else if (target is OneOfSchema && _classOf(schema) == null) {
      // A union with no class (inside a component array or a map) may hold
      // any JSON value.
      return (type: 'Object?', decoder: value);
    } else {
      type = _classOf(schema) ?? 'Map<String, dynamic>';
      decoder =
          type == 'Map<String, dynamic>'
              ? '$type.from(($value as Map))'
              : _layout.isPolymorphicUnion(type)
              ? '$type.fromJson($value)'
              : '$type.fromJson(($value as Map<String, dynamic>))';
    }
    return guardNull && _isNullableItem(schema)
        ? (type: '$type?', decoder: '$value == null ? null : $decoder')
        : (type: type, decoder: decoder);
  }

  bool _isUnformattedNumber(PrimitiveSchema schema) =>
      schema.primitiveType == 'number' &&
      schema.format != 'float' &&
      schema.format != 'double';

  SchemaObject? _responseMap(SchemaObject schema) => switch (aliasTarget(
    schema,
  )) {
    ObjectSchema(
      name: null,
      properties: [],
      additionalProperties: final SchemaObject value,
    ) =>
      value,
    _ => null,
  };

  /// The primitive [schema] is, or wraps as an `allOf` of a single `$ref` (a
  /// typedef component, possibly made nullable); null when it is neither.
  /// Binary content is not a JSON scalar and is left to the media type.
  PrimitiveSchema? _scalarOf(SchemaObject schema) {
    final target = aliasTarget(schema);
    return target is PrimitiveSchema && !target.isBinary ? target : null;
  }

  /// [_scalarOf], plus binary content, which inside a JSON body is a string.
  PrimitiveSchema? _jsonScalarOf(SchemaObject schema) => switch (aliasTarget(
    schema,
  )) {
    final PrimitiveSchema primitive => primitive,
    _ => null,
  };

  /// The Dart type of the wire value of [schema], and the cast of [value] to
  /// it (mirrors ModelGenerator's enum decoding).
  ({String type, String decoder}) _enumFromWire(
    EnumSchema schema,
    String value,
  ) => switch (schema.enumType) {
    'integer' => (type: 'int', decoder: '$value as int'),
    'number' => (type: 'double', decoder: '($value as num).toDouble()'),
    'boolean' => (type: 'bool', decoder: '$value as bool'),
    _ => (type: 'String', decoder: '$value as String'),
  };

  /// What the `fromJson` of the enum class [cls] is given for the JSON value
  /// [value], otherwise decoded by [decoder]: a number enum may take the wire
  /// `num` itself.
  String _enumArgument(
    String cls,
    EnumSchema target,
    String value,
    String decoder,
  ) =>
      target.enumType == 'number' && _layout.enumTakesNum(cls)
          ? '$value as num'
          : decoder;

  /// Decodes the JSON value [value] of the primitive [schema] (mirrors
  /// ModelGenerator's primitive decoding).
  String _scalarFromJson(PrimitiveSchema schema, String value) {
    final strong = _scalars.fromJson(
      schema.primitiveType,
      schema.format,
      value,
    );
    if (strong != null) return strong;
    if (schema.primitiveType == 'string' && schema.format == 'date-time') {
      return _dateTimeConverter == DateTimeConverter.timestamp
          ? 'DateTime.fromMillisecondsSinceEpoch($value as int)'
          : 'DateTime.parse($value as String)';
    }
    return switch (schema.primitiveType) {
      'string' => '$value as String',
      'integer' => '$value as int',
      'number' => '($value as num).toDouble()',
      numericPrimitiveType => '$value as num',
      'boolean' => '$value as bool',
      _ => value,
    };
  }

  String _itemType(SchemaObject items, OperationItem op) {
    if (isUntypedSchema(items)) return 'Object?';
    if (items.name != null) {
      try {
        final type = _registry.dartClassName(items.name!);
        return items.isNullable ? '$type?' : type;
      } on StateError {
        return 'Map<String, dynamic>';
      }
    }
    return 'Map<String, dynamic>';
  }

  /// The generated class of [schema], by its own name or else by [name]; null
  /// when there is none.
  /// The enum class decoding [schema], which resolves to the enum [target], or
  /// `null` when it is only its wire value. An `allOf` around an inline enum
  /// has a class of its own, but that one is an object model, not an enum.
  String? _enumClassOf(SchemaObject schema, EnumSchema target, [String? name]) {
    if (schema is AllOfSchema && target.name == null) return null;
    return _classOf(schema, name) ?? _classOf(target);
  }

  String? _classOf(SchemaObject schema, [String? name]) {
    final specName = schema.name ?? name;
    if (specName == null) return null;
    try {
      return _registry.dartClassName(specName);
    } on StateError {
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // Request body plan
  // ---------------------------------------------------------------------------

  /// Decides how the method of [op] takes and sends its request body.
  ///
  /// The media type was chosen by the parser (see [selectMediaType]): a JSON
  /// body is typed and sent as JSON; a form body (url-encoded or multipart)
  /// is typed with its model and encoded field by field; anything else, and a
  /// form body whose schema is not an object, is taken untyped and sent as-is.
  _BodyPlan _planBody(OperationItem op) {
    final plan = _planBodyOf(op);
    // A GET-like method never sends its body (see _buildDioCallStatements),
    // so there is nothing to encode.
    return _getLikeMethods.contains(op.method.toLowerCase())
        ? plan.withoutEncoding()
        : plan;
  }

  _BodyPlan _planBodyOf(OperationItem op) {
    final requestBody = op.requestBody;
    final kind = requestBody?.kind;
    if (requestBody == null || kind == null) return const _BodyPlan();
    final mediaType = requestBody.mediaType ?? 'application/json';
    final required = requestBody.required;
    final declared = requestBody.schema;
    final target = declared == null ? null : aliasTarget(declared);
    final schema =
        kind == MediaTypeKind.json && target is ArraySchema ? target : declared;
    final nullable = declared != null && _layout.isNullable(declared);

    // A null-only schema (`enum: [null]`, `type: 'null'`) has no model, so
    // the method takes no body. A JSON body is sent as the literal `null`; a
    // form body carries nothing.
    if (schema is NullSchema) {
      if (kind != MediaTypeKind.json) return const _BodyPlan();
      return _BodyPlan(
        data: CodeExpression(const Code("'null'")),
        contentType: CodeExpression(Code(dartStringLiteral(mediaType))),
      );
    }

    switch (kind) {
      case MediaTypeKind.json:
        if (schema == null) {
          return _BodyPlan(
            warnings: [
              'the "$mediaType" request body declares no schema; the method '
                  'takes no body.',
            ],
          );
        }
        final type = _resolveBodyType(op);
        // A scalar or a list of scalars is neither a Map nor a List<Map>, so
        // Dio would neither encode it as JSON nor declare it as JSON (it calls
        // toString, and sends a String unquoted): it is encoded here, and Dio
        // sends the resulting String as `application/json`. A required
        // nullable body takes `null` and sends a JSON `null`.
        if (_isScalarJson(schema)) {
          final sendsNull = required && nullable;
          final wire = _scalarWire(schema, 'body', nullable: sendsNull);
          return _BodyPlan(
            type: sendsNull ? '$type?' : type,
            required: required,
            isTyped: true,
            data: CodeExpression(
              Code(
                required
                    ? 'jsonEncode($wire)'
                    : 'body == null ? null : jsonEncode($wire)',
              ),
            ),
            needsJsonEncode: true,
            contentType: CodeExpression(Code(dartStringLiteral(mediaType))),
          );
        }
        // A union with a non-object branch may hold a scalar or a list, which
        // Dio would write with toString: it is encoded here too.
        if (_layout.isPolymorphicUnion(type)) {
          final sendsNull = required && nullable;
          const encoded = 'jsonEncode(body.toJson())';
          return _BodyPlan(
            type: sendsNull ? '$type?' : type,
            required: required,
            isTyped: true,
            data: CodeExpression(
              Code(
                sendsNull
                    ? "body == null ? 'null' : $encoded"
                    : required
                    ? encoded
                    : 'body == null ? null : $encoded',
              ),
            ),
            needsJsonEncode: true,
            contentType: CodeExpression(Code(dartStringLiteral(mediaType))),
          );
        }
        if (required && nullable && !isUntypedSchema(schema)) {
          final wire =
              _wireArrayExpr(schema, 'body', false, 0) ??
              (type.startsWith('List<') || type == 'Map<String, dynamic>'
                  ? 'body'
                  : 'body.toJson()');
          return _BodyPlan(
            type: '$type?',
            required: true,
            isTyped: true,
            data: CodeExpression(Code("body == null ? 'null' : $wire")),
            contentType: CodeExpression(Code(dartStringLiteral(mediaType))),
          );
        }
        final isScalar = schema is PrimitiveSchema || schema is EnumSchema;
        final items = _wireArrayExpr(schema, 'body', !required, 0);
        return _BodyPlan(
          type: type,
          required: required,
          isTyped: !isUntypedSchema(schema),
          data:
              isUntypedSchema(schema)
                  ? _untypedJsonBodyExpr()
                  : isScalar
                  ? _scalarJsonBodyExpr(schema, required)
                  : items != null
                  ? CodeExpression(Code(items))
                  : _buildBodyExpr(type, required),
          needsJsonEncode: isUntypedSchema(schema) || isScalar,
          // Dio sends a map as `application/json` by default; any other JSON
          // media type has to be set explicitly, and so does an untyped body,
          // which may be a list or a scalar Dio would send as `toString()`,
          // like a list of untyped items.
          contentType:
              mediaType == 'application/json' &&
                      !isUntypedSchema(schema) &&
                      !isScalar &&
                      schema is! ArraySchema
                  ? null
                  : CodeExpression(Code(dartStringLiteral(mediaType))),
        );
      case MediaTypeKind.formUrlEncoded:
      case MediaTypeKind.multipart:
        return _planFormBody(op, requestBody);
      case MediaTypeKind.text:
      case MediaTypeKind.other:
        return _planUntypedBody(
          op,
          requestBody,
          'the request body media type "$mediaType" is not typed',
        );
    }
  }

  _BodyPlan _planFormBody(OperationItem op, RequestBodyObject requestBody) {
    final mediaType = requestBody.mediaType!;
    final isMultipart = requestBody.kind == MediaTypeKind.multipart;
    final required = requestBody.required;
    final schema = requestBody.schema;
    if (schema == null) {
      return _planUntypedBody(
        op,
        requestBody,
        'the "$mediaType" request body declares no schema',
      );
    }

    // An untyped schema has no fields to encode: the value is sent as it is.
    if (isUntypedSchema(schema) || isUntypedSchema(_formSchema(schema))) {
      return _planUntypedBody(
        op,
        requestBody,
        'the "$mediaType" request body schema is untyped',
      );
    }

    final type = _resolveBodyType(op);
    final warnings = <String>[];
    final docs = [
      isMultipart
          ? '[body] is sent as `multipart/form-data`, encoded into a new '
              '[${dioRef('FormData')}] on every call. A [${dioRef('FormData')}] can be sent only once: '
              'an interceptor that sends this request again (a token refresh, '
              'a retry) has to send a copy, '
              '`(options.data as ${dioRef('FormData')}).clone()`, instead of the same '
              'instance.'
          : '[body] is sent as `application/x-www-form-urlencoded`.',
    ];
    _BodyPlan plan({
      List<String> statements = const [],
      required Expression data,
      bool needsJsonEncode = false,
    }) => _BodyPlan(
      type: type,
      required: required,
      isTyped: true,
      statements: statements,
      data: data,
      // Dio derives the multipart Content-Type, boundary included, from the
      // FormData itself.
      contentType:
          isMultipart
              ? null
              : refer(dioRef('Headers')).property('formUrlEncodedContentType'),
      docs: docs,
      warnings: warnings,
      needsJsonEncode: needsJsonEncode,
    );

    // A free-form object: the map is handed to Dio as it is.
    if (type == 'Map<String, dynamic>') {
      return plan(data: _formMapExpr(null, isMultipart, required));
    }

    final modelName = requestBodySchemaName(op);
    // A discriminated base is a sealed union of its subtypes: it has no
    // fields of its own to encode.
    if (modelName != null &&
        _layout.oneOfPlan.branchesOf(modelName).isNotEmpty) {
      return _planUntypedBody(
        op,
        requestBody,
        'the "$mediaType" request body schema is a union of several schemas, '
        'not a single object',
      );
    }
    final formSchema = _formSchema(schema);
    final properties =
        modelName == null
            ? null
            : formProperties(
              formSchema,
              modelName,
              _registry,
              requestBody.encoding,
              _constDefaults,
              _layout,
            );
    if (properties == null) {
      return _planUntypedBody(
        op,
        requestBody,
        'the "$mediaType" request body schema is not an object',
      );
    }

    if (formSchema
        case ObjectSchema(
          :final additionalProperties,
          properties: final declared,
        )
        when additionalProperties != null &&
            additionalProperties != false &&
            declared.every((p) => p.specName != 'additionalProperties')) {
      // A model that is nothing but a map sends that map.
      if (properties.isEmpty) {
        final map = _formMapExpr('additionalProperties', isMultipart, required);
        return plan(
          data:
              !isMultipart && _layout.jsonMayHoldNull(formSchema)
                  ? refer('_withoutNulls').call([map])
                  : map,
        );
      }
      warnings.add(
        'the additional properties of the "$mediaType" request body are not '
        'sent, only its declared properties.',
      );
    }

    for (final p in properties) {
      final contentType = p.encoding?.contentType;
      if (contentType != null && isBinarySchema(p.schema)) {
        docs.add(
          'The spec expects the `${p.wireName}` file as `$contentType`: set '
          'it as the `contentType` of its [${dioRef('MultipartFile')}].',
        );
      }
    }

    final encoder = FormBodyEncoder(_dateTimeConverter, warnings.add, _scalars);
    if (isMultipart) {
      final adds = encoder.multipartStatements(properties);
      return plan(
        statements: [
          'final formData = ${dioRef('FormData')}();',
          if (required)
            ...adds
          else if (adds.isNotEmpty) ...[
            'if (body != null) {',
            ...adds,
            '}',
          ],
        ],
        data:
            required
                ? refer('formData')
                : CodeExpression(const Code('body == null ? null : formData')),
        needsJsonEncode: adds.any((line) => line.contains('jsonEncode(')),
      );
    }

    var toJson =
        required
            ? refer('body').property('toJson').call([])
            : refer('body').nullSafeProperty('toJson').call([]);
    // Dio would send a null as a bare key: a form leaves it out.
    final nulls = [
      for (final p in properties)
        if (p.writesNull) dartStringLiteral(p.wireName),
    ];
    // The additional properties are part of `toJson()` too.
    final extras = switch (formSchema) {
      ObjectSchema(:final additionalProperties) => additionalProperties,
      AllOfSchema() => flattenAllOf(formSchema).additionalProperties,
      _ => null,
    };
    if (properties.any((p) => _layout.jsonMayHoldNull(p.schema)) ||
        extras != null &&
            _layout.jsonMayHoldNull(
              ObjectSchema(
                properties: const [],
                required: const [],
                additionalProperties: extras,
              ),
            )) {
      toJson = CodeExpression(
        Code(
          '${required ? '' : 'body == null ? null : '}'
          '_withoutNulls(body.toJson()) as Map<String, dynamic>',
        ),
      );
    } else if (nulls.isNotEmpty) {
      final cascade = required ? '..' : '?..';
      toJson = CodeExpression(
        Code(
          '${toJson.accept(DartEmitter())}${cascade}removeWhere('
          '(k, v) => v == null && const <String>{${nulls.join(', ')}}.contains(k))',
        ),
      );
    }
    final listFormats = encoder.urlEncodedListFormats(properties);
    if (listFormats.isEmpty) return plan(data: toJson);
    final adjustments = [
      for (final MapEntry(:key, :value) in listFormats.entries) ...[
        'if (formFields[${dartStringLiteral(key)}] '
            'case final List<dynamic> value) {',
        'formFields[${dartStringLiteral(key)}] = ${dioRef('ListParam')}(value, $value);',
        '}',
      ],
    ];
    return plan(
      statements: [
        'final formFields = ${toJson.accept(DartEmitter())};',
        if (required)
          ...adjustments
        else ...[
          'if (formFields != null) {',
          ...adjustments,
          '}',
        ],
      ],
      data: refer('formFields'),
    );
  }

  /// The `data:` of a form body sent as a map: `body` itself, or its
  /// [member] when given.
  Expression _formMapExpr(String? member, bool isMultipart, bool required) {
    final map = member == null ? 'body' : 'body.$member';
    if (!isMultipart) {
      // An optional body is null: so is the map.
      return CodeExpression(
        Code(required || member == null ? map : 'body?.$member'),
      );
    }
    // `body` is promoted to non-null past the null check.
    return CodeExpression(
      Code(
        required
            ? '${dioRef('FormData')}.fromMap($map)'
            : 'body == null ? null : ${dioRef('FormData')}.fromMap($map)',
      ),
    );
  }

  /// A body the method takes as `Object` and sends as-is, with the media type
  /// declared by the spec as `Content-Type` — overridable through a
  /// `contentType` parameter. [reason] starts the build warning.
  _BodyPlan _planUntypedBody(
    OperationItem op,
    RequestBodyObject requestBody,
    String reason,
  ) {
    final mediaType = requestBody.mediaType!;
    // A media type range (`*/*`, `image/*`) is not a valid Content-Type: the
    // caller has to name one.
    final defaultContentType = mediaType.contains('*') ? null : mediaType;
    final taken = {..._parameterNames(op).values};
    final contentTypeParam =
        taken.add('contentType')
            ? 'contentType'
            : uniqueName('bodyContentType', taken);
    return _BodyPlan(
      type: 'Object',
      required: requestBody.required,
      data: refer('body'),
      contentType: refer(contentTypeParam),
      contentTypeParam: contentTypeParam,
      contentTypeDefault: defaultContentType,
      docs: [
        '[body] is sent as it is, with the `Content-Type` [$contentTypeParam] '
            '(the spec declares `$mediaType`): pass a `String`, a `Uint8List` '
            'or a `Stream<List<int>>`.',
      ],
      warnings: [
        defaultContentType == null
            ? '$reason; the method takes it as `Object body`, sent as it is '
                'with a required `$contentTypeParam` (the spec only declares '
                'the range "$mediaType").'
            : '$reason; the method takes it as `Object body`, sent as it is '
                'with the Content-Type "$mediaType" (overridable through '
                '`$contentTypeParam`).',
      ],
    );
  }

  /// The object schema encoded field by field for a form body: an anonymous
  /// single-member `allOf` (`allOf: [$ref]`) stands for its member.
  SchemaObject _formSchema(SchemaObject schema) => switch (schema) {
    AllOfSchema() when schema.name == null && schema.schemas.length == 1 =>
      schema.schemas.first,
    _ => schema,
  };

  // ---------------------------------------------------------------------------
  // Request body type resolution
  // ---------------------------------------------------------------------------

  /// The Dart type of an item of an array body: scalars, nested arrays and
  /// unnamed enums are their wire types, the other items are looked up. An
  /// item that admits `null` is nullable.
  String _bodyItemType(SchemaObject items, OperationItem op) {
    final String type;
    if (_scalarOf(items) case final scalar?) {
      type = _paramBaseType(scalar);
    } else if (aliasTarget(items) case final ArraySchema array) {
      type = 'List<${_bodyItemType(array.items, op)}>';
    } else if (items is EnumSchema && items.name == null) {
      type = switch (items.enumType) {
        'integer' => 'int',
        'number' => 'double',
        'boolean' => 'bool',
        _ => 'String',
      };
    } else if (_classlessUnion(items) != null) {
      type = 'Object';
    } else {
      type = _itemType(items, op);
    }
    return _isNullableItem(items) && !type.endsWith('?') ? '$type?' : type;
  }

  bool _isStrongSchema(SchemaObject schema) =>
      schema is PrimitiveSchema &&
      _scalars.isStrong(schema.primitiveType, schema.format);

  /// The expression converting the items of [value], a JSON array body of
  /// [schema], with the configured scalar encoders, or null when it is not an
  /// array or is sent as it is.
  String? _wireArrayExpr(
    SchemaObject schema,
    String value,
    bool nullable,
    int depth,
  ) {
    if (schema is! ArraySchema) return null;
    final item = 'e$depth';
    // Written once: asking first whether there is anything to convert would
    // double the work at every level of nested arrays.
    final wire = _bodyItemWire(schema.items, item, depth + 1);
    if (wire == null) return null;
    return '$value${nullable ? '?.' : '.'}map(($item) => $wire).toList()';
  }

  /// The expression converting [item], an item of a JSON array body, or null
  /// when it is sent as it is.
  String? _bodyItemWire(SchemaObject items, String item, int depth) {
    final nullable = _isNullableItem(items);
    if (aliasTarget(items) case final ArraySchema array) {
      return _wireArrayExpr(array, item, nullable, depth);
    }
    if (_classlessUnion(items) != null) {
      return _unionWire(item, [items], depth: depth, body: true);
    }
    if (_mapWire(items, item, nullable, depth, body: true) case final wire?) {
      return wire;
    }
    final wire = _scalarWire(items, item, nullable: nullable);
    return wire == item ? null : wire;
  }

  String _resolveBodyType(OperationItem op) {
    final schema = op.requestBody?.schema;
    if (schema == null) return 'Map<String, dynamic>';
    // Untyped: nullable when optional, so the `?` is added by the caller.
    if (isUntypedSchema(schema)) return 'Object';

    // A scalar body is its Dart scalar, even when it is a named component
    // (that one is only a typedef).
    if (schema is PrimitiveSchema) return _paramBaseType(schema);

    // A primitive body (a typedef component such as a `num` union) has no
    // class and no toJson: it is sent as its Dart type (see _buildBodyExpr).
    final scalar = _scalarOf(schema);
    if (scalar != null) return _paramBaseType(scalar);

    if (aliasTarget(schema) case final ArraySchema array) {
      return 'List<${_bodyItemType(array.items, op)}>';
    }
    if (schema.name != null) {
      try {
        return _registry.dartClassName(schema.name!);
      } on StateError {
        return 'Map<String, dynamic>';
      }
    }
    // Inline request body schema
    final base = _methodBaseName(op);
    final computedName = '$base${op.requestBody?.suffix ?? ''}Request';
    try {
      return _registry.dartClassName(computedName);
    } on StateError {
      return 'Map<String, dynamic>';
    }
  }

  // ---------------------------------------------------------------------------
  // Parameter type resolution
  // ---------------------------------------------------------------------------

  String _schemaParamType(SchemaObject schema, {required bool required}) {
    final baseType = _paramBaseType(schema);
    return required ? baseType : '$baseType?';
  }

  String _paramBaseType(SchemaObject schema) {
    // _CyclicRefSchema is private to schema_object.dart; use isCyclicRef() to
    // detect it before entering the switch. Cyclic refs used as parameter types
    // are resolved using the target type name and emitted as a late field.
    if (isCyclicRef(schema)) {
      final targetName = cyclicRefTargetName(schema);
      final targetClass = _registry.dartClassName(targetName);
      onWarning?.call(
        'Cyclic reference detected for type "$targetName" — emitting late field '
        'of type "$targetClass" for parameter.',
      );
      return targetClass;
    }
    return switch (schema) {
      PrimitiveSchema(:final primitiveType, :final format)
          when _scalars.isStrong(primitiveType, format) =>
        _scalars.dartType(primitiveType, format)!,
      // Mirrors ModelGenerator's primitive mapping: string + date-time is a
      // DateTime, not a String.
      PrimitiveSchema(primitiveType: 'string', format: 'date-time') =>
        'DateTime',
      PrimitiveSchema(primitiveType: 'string') => 'String',
      PrimitiveSchema(primitiveType: 'integer') => 'int',
      PrimitiveSchema(primitiveType: 'number') => 'double',
      PrimitiveSchema(primitiveType: numericPrimitiveType) => 'num',
      PrimitiveSchema(primitiveType: 'boolean') => 'bool',
      ArraySchema() =>
        'List<${_paramBaseType(schema.items)}'
            '${_isNullableItem(schema.items) ? '?' : ''}>',
      AnySchema() => 'Object',
      ObjectSchema() when schema.name != null => _registry.dartClassName(
        schema.name!,
      ),
      EnumSchema() when schema.name != null => _registry.dartClassName(
        schema.name!,
      ),
      // An inline enum parameter has no class: it is its wire value.
      EnumSchema(enumType: 'integer') => 'int',
      EnumSchema(enumType: 'number') => 'double',
      EnumSchema(enumType: 'boolean') => 'bool',
      EnumSchema() => 'String',
      AllOfSchema() when schema.name != null => _registry.dartClassName(
        schema.name!,
      ),
      OneOfSchema() when schema.name != null => _registry.dartClassName(
        schema.name!,
      ),
      OneOfSchema() when isClasslessValueUnion(schema) => 'Object',
      // Anonymous allOf (e.g. allOf: [$ref, {nullable: true}] in OpenAPI 3.0):
      // extract the type from the first meaningful schema in the list.
      AllOfSchema() when schema.schemas.isNotEmpty => _paramBaseType(
        schema.schemas.first,
      ),
      _ => 'Map<String, dynamic>',
    };
  }

  /// Whether an array item admits `null`, directly or through the anonymous
  /// `allOf` wrapper of OpenAPI 3.0.
  bool _isNullableItem(SchemaObject items) =>
      isUntypedSchema(items) ||
      _layout.isNullable(items) ||
      _effectiveSchema(items).isNullable;

  /// Returns true when a query/header param needs `.toJson()` to serialize correctly.
  ///
  /// Enums, objects, and named allOf/oneOf wrappers have a `.toJson()` method.
  /// Primitives and anonymous schemas do not.
  bool _paramNeedsToJson(SchemaObject schema) {
    final effective = _effectiveSchema(schema);
    // An untyped alias is an `Object?`, not a generated class.
    if (isUntypedSchema(schema) || isUntypedSchema(effective)) return false;
    return switch (effective) {
      EnumSchema() when effective.name != null => true,
      ObjectSchema() when effective.name != null => true,
      AllOfSchema() when effective.name != null => true,
      OneOfSchema() when effective.name != null => true,
      _ => false,
    };
  }

  // ---------------------------------------------------------------------------
  // Path interpolation
  // ---------------------------------------------------------------------------

  /// The path argument of the Dio call: the interpolated path, made absolute
  /// with the first of the operation's own `servers` (declared on the
  /// operation or its path item) so it does not follow the client's base URL.
  String _requestPath(
    OperationItem op,
    List<ParameterObject> pathParams,
    _ParameterNames names, {
    List<ServerObject>? servers,
  }) {
    final path = _interpolatePath(op.path, pathParams, names);
    final own = servers ?? op.servers;
    if (own.isEmpty) return path;
    var server = own.first.defaultUrl;
    while (server.endsWith('/')) {
      server = server.substring(0, server.length - 1);
    }
    final escaped = server
        .replaceAll(r'\', r'\\')
        .replaceAll("'", r"\'")
        .replaceAll(r'$', r'\$');
    return "'$escaped${path.substring(1)}";
  }

  String _interpolatePath(
    String path,
    List<ParameterObject> pathParams,
    _ParameterNames names,
  ) {
    final buffer = StringBuffer("'");
    var last = 0;
    for (final match in RegExp(r'\{([^}]+)\}').allMatches(path)) {
      final param = pathParams.where((p) => p.name == match.group(1));
      if (param.isEmpty) continue;
      buffer.write(_escapePathText(path.substring(last, match.start)));
      // The value is written in the style of the parameter, each piece
      // percent-encoded (`Uri.encodeComponent` takes a String, so what is not
      // one is converted first; generated types use their wire value).
      buffer.write('\${${_styledValueText(param.first, names, encode: true)}}');
      last = match.end;
    }
    buffer.write(_escapePathText(path.substring(last)));
    buffer.write("'");
    return buffer.toString();
  }

  String _escapePathText(String text) => text
      .replaceAll(r'\', r'\\')
      .replaceAll("'", r"\'")
      .replaceAll(r'$', r'\$')
      .replaceAll('\n', r'\n')
      .replaceAll('\r', r'\r');

  /// Unwraps anonymous compositions and references to scalar or array aliases.
  /// Named compositions with a generated class keep their own representation.
  SchemaObject _effectiveSchema(SchemaObject schema) {
    if (schema is! AllOfSchema || schema.schemas.isEmpty) return schema;
    final member = _effectiveSchema(schema.schemas.first);
    if (schema.name == null ||
        (schema.schemas.length == 1 &&
            schema.name == schema.schemas.single.name &&
            (member is PrimitiveSchema || member is ArraySchema))) {
      return member;
    }
    return schema;
  }

  /// Whether [schema] already produces a Dart `String`, i.e. needs no
  /// conversion before [Uri.encodeComponent].
  ///
  /// `format: date-time` is excluded on purpose: it maps to `DateTime`, not to
  /// `String` (see [_paramBaseType]), so it needs an explicit conversion.
  bool _pathParamIsString(SchemaObject schema) {
    final effective = _effectiveSchema(schema);
    return effective is PrimitiveSchema &&
        effective.primitiveType == 'string' &&
        effective.format != 'date-time' &&
        !_scalars.isStrong(effective.primitiveType, effective.format);
  }

  /// The expression writing the strong scalar [access] as text, or null when
  /// [schema] is not one.
  String? _strongText(SchemaObject schema, String access) =>
      switch (_effectiveSchema(schema)) {
        PrimitiveSchema(:final primitiveType, :final format) => _scalars.text(
          primitiveType,
          format,
          access,
        ),
        _ => null,
      };

  /// Whether [schema] produces a Dart `DateTime` and therefore has to be
  /// serialized explicitly before being written to a URL or a query string.
  bool _paramIsDateTime(SchemaObject schema) {
    final effective = _effectiveSchema(schema);
    return effective is PrimitiveSchema &&
        effective.primitiveType == 'string' &&
        effective.format == 'date-time';
  }

  /// Whether [schema] is a `date` mapped to a Dart `DateTime`.
  bool _paramIsDate(SchemaObject schema) {
    final effective = _effectiveSchema(schema);
    return effective is PrimitiveSchema &&
        effective.primitiveType == 'string' &&
        effective.format == 'date' &&
        _scalars.isStrong(effective.primitiveType, effective.format);
  }

  /// The expression serializing the `DateTime` held by [dartName].
  ///
  /// TODO: the configured `date_time_converter` is not honoured here. Unlike
  /// `ModelGenerator`, [ServiceGenerator] is not given the `DateTimeConverter`,
  /// so path and query parameters are always serialized as ISO-8601 (the
  /// default converter) even when models use the `timestamp` converter.
  String _dateTimeToWire(String dartName) => '$dartName.toIso8601String()';

  List<ParameterObject> _extractPathParamOrder(
    String path,
    List<ParameterObject> pathParams,
  ) {
    // Extract param names in order they appear in the path template
    final paramNames =
        RegExp(
          r'\{([^}]+)\}',
        ).allMatches(path).map((m) => m.group(1)!).toList();

    final result = <ParameterObject>[];
    for (final name in paramNames) {
      final param = pathParams.where((p) => p.name == name).firstOrNull;
      if (param != null) result.add(param);
    }
    return result;
  }

  // ---------------------------------------------------------------------------
  // Dio method selection
  // ---------------------------------------------------------------------------

  String _dioMethodName(String method) {
    return switch (method) {
      'get' => 'get',
      'post' => 'post',
      'put' => 'put',
      'patch' => 'patch',
      'delete' => 'delete',
      'head' => 'head',
      // 'options' intentionally falls through to 'request' — _dio.options is a
      // BaseOptions property, not a callable HTTP method. All OPTIONS requests
      // must use _dio.request(options: Options(method: 'OPTIONS', ...)).
      _ => 'request', // options, trace, and any other non-standard verbs
    };
  }

  // ---------------------------------------------------------------------------
  // Naming helpers
  // ---------------------------------------------------------------------------

  /// Derives the PascalCase base name for an operation.
  String _methodBaseName(OperationItem op) => op.baseName;

  /// Names the generated code gives to the parameters it declares itself and
  /// to its locals: a spec parameter must not take any of them.
  static const _reservedParameterNames = {
    'body',
    'headers',
    'extra',
    'cancelToken',
    'validateStatus',
    'onSendProgress',
    'onReceiveProgress',
    'specHeaders',
    'queryParameters',
    'reservedQuery',
    'requestPath',
    'response',
    'data',
    'formData',
    'formFields',
    'item',
    ..._reservedFunctionNames,
  };

  /// Top-level functions the generated code calls unprefixed: a parameter or
  /// a method must not take their names and shadow them.
  static const Set<String> _reservedFunctionNames = {
    'jsonEncode',
    'jsonDecode',
    'identical',
  };

  /// The Dart name of each parameter of [op] that the method takes (path,
  /// query, header and cookie ones), unique among them and clear of the parameters
  /// and locals the generated code declares itself. Every use of a parameter
  /// — signature, dartdoc, serialization, path interpolation — reads this one
  /// mapping.
  _ParameterNames _parameterNames(
    OperationItem op, [
    List<ParameterObject>? parameters,
  ]) {
    final all = parameters ?? op.parameters;
    final params = [
      for (final p in all)
        if (p.location == 'path' ||
            p.location == 'query' ||
            p.location == 'querystring' ||
            p.location == 'header')
          p,
    ];
    final cookies = [
      for (final p in all)
        if (p.location == 'cookie') p,
    ];
    List<String> allocate(List<ParameterObject> group, Set<String> reserved) =>
        allocateUniqueNames([
          for (final p in group) toMemberIdentifier(p.name),
        ], reserved: reserved);
    // Cookie names are allocated after the others are final, so they never
    // rename another argument.
    final reserved = {
      ..._reservedParameterNames,
      // The local the cookie pairs are collected in.
      if (cookies.isNotEmpty) 'specCookies',
      if (_streamOf(op) != null) 'receiveTimeout',
    };
    final names = allocate(params, reserved);
    final cookieNames = allocate(cookies, {...reserved, ...names});
    return Map.identity()..addAll({
      for (var i = 0; i < params.length; i++) params[i]: names[i],
      for (var i = 0; i < cookies.length; i++) cookies[i]: cookieNames[i],
    });
  }

  static const _standardMethods = {
    'get',
    'put',
    'post',
    'delete',
    'options',
    'head',
    'patch',
    'trace',
  };

  /// The Dart method name of each operation of one service: unique within the
  /// service.
  ///
  /// Two operations whose ids convert to the same name keep both: the later
  /// one gets a numeric suffix.
  Map<OperationItem, String> _allocateMethodNames(List<OperationItem> ops) {
    // The standard operations are named before the 3.2 ones, their further
    // media types included: different base names can still convert to the
    // same member name. In each group the methods of the further media types
    // come last, numbered around the names the spec's own operations have.
    // The streams a response can also be read as follow them.
    int rank(OperationItem op) =>
        (_standardMethods.contains(op.method.toLowerCase()) ? 0 : 3) +
        (op.responseSuffix.isNotEmpty
            ? 2
            : (op.requestBody?.suffix.isNotEmpty ?? false)
            ? 1
            : 0);

    final ordered = [
      for (var r = 0; r < 6; r++)
        for (final op in ops)
          if (rank(op) == r) op,
    ];
    final names = allocateUniqueNames([
      for (final op in ordered)
        toMemberIdentifier(
          '${_methodBaseName(op)}${op.requestBody?.suffix ?? ''}'
          '${op.responseSuffix}',
        ),
    ], reserved: _reservedFunctionNames);
    return {for (var i = 0; i < ordered.length; i++) ordered[i]: names[i]};
  }

  /// Reports every `operationId` used by more than one operation, once per id.
  ///
  /// `operationId` must be unique, but merged or hand-written specs break that.
  /// The generated code stays valid anyway: operations are named in spec order
  /// (paths as written, methods in the parser's fixed order), the first one
  /// keeps the plain name and the others get a numeric suffix (`getThing`,
  /// `getThing2`), for the method and for the inline models.
  void _warnDuplicateOperationIds(SpecDocument document) {
    final byId = <String, List<OperationItem>>{};
    for (final op in document.operations) {
      if (op.operationId case final id?) {
        byId.putIfAbsent(id, () => []).add(op);
      }
    }
    for (final MapEntry(key: id, value: ops) in byId.entries) {
      if (ops.length < 2) continue;
      onWarning?.call(
        'Duplicate operationId "$id" is used by ${ops.length} operations: '
        '${ops.map((op) => '${op.method.toUpperCase()} ${op.path}').join(', ')}. '
        'Each gets a method and models of its own, named after the first '
        'one with a numeric suffix; give the operations unique operationIds '
        'to name them yourself.',
      );
    }
  }

  /// [op], then one copy per further media type of its request body (see
  /// [OperationItem.requestVariants]). A GET-like operation never sends its
  /// body, so it has no such variants. Each is followed by one per stream its
  /// response can also be read as.
  List<OperationItem> _methodVariants(OperationItem op) {
    final primary = _isHead(op) ? null : _selectPrimary2xx(op);
    return [
      for (final variant
          in _getLikeMethods.contains(op.method.toLowerCase())
              ? [op]
              : op.requestVariants) ...[
        variant,
        if (primary != null) ...variant.responseVariants(primary),
      ],
    ];
  }

  /// How build warnings name [op].
  String _opLabel(OperationItem op) {
    final label = op.operationId ?? '${op.method} ${op.path}';
    final body = op.requestBody;
    return body != null && body.suffix.isNotEmpty
        ? '$label (${body.mediaType})'
        : label;
  }

  /// Splits [paragraph] into dartdoc lines that fit in 80 columns once
  /// indented and prefixed with `/// ` (6 characters).
  List<String> _wrapDoc(String paragraph) {
    final lines = <String>[];
    var line = '';
    for (final word in paragraph.split(' ')) {
      if (line.isNotEmpty && line.length + 1 + word.length > 74) {
        lines.add(line);
        line = word;
      } else {
        line = line.isEmpty ? word : '$line $word';
      }
    }
    if (line.isNotEmpty) lines.add(line);
    return lines;
  }

  // [toSnakeCase] and [tagToSnake] are shared utilities from name_converter.dart.
}

/// The Dart name of each parameter of an operation, by identity.
typedef _ParameterNames = Map<ParameterObject, String>;

/// What a generated method returns: [futureType], built from the decoded
/// type and its nullability rather than parsed back out of a type string.
final class _ReturnType {
  /// Dart type of a single body, or of each item of a list body.
  final String decodedClass;
  final bool isList;

  /// Whether the body may be `null` (`Future<X?>`, `Future<List<X>?>`).
  final bool isNullable;

  /// Expression decoding a list element named `e`.
  final String? itemDecoder;

  /// The primitive decoded for a single scalar response.
  final PrimitiveSchema? scalar;

  /// The expression decoding `data`, when [decodedClass] does not determine it.
  final String? decoder;

  /// Whether the body is a bare JSON value (an enum) rather than an object.
  final bool isJsonValue;

  const _ReturnType.single(
    this.decodedClass, {
    this.isNullable = false,
    this.scalar,
    this.decoder,
    this.isJsonValue = false,
  }) : isList = false,
       itemDecoder = null;

  const _ReturnType.list(
    this.decodedClass, {
    this.isNullable = false,
    required this.itemDecoder,
  }) : isList = true,
       scalar = null,
       decoder = null,
       isJsonValue = false;

  static const void$ = _ReturnType.single('void');

  bool get isVoid => decodedClass == 'void';

  /// A body decoded as a plain JSON map, with no generated class.
  bool get isMap =>
      !isList && scalar == null && decodedClass == 'Map<String, dynamic>';

  String get dartType {
    final q = isNullable ? '?' : '';
    if (!isList) return '$decodedClass$q';
    return 'List<$decodedClass>$q';
  }

  String get futureType => 'Future<$dartType>';
}

enum _ResponseKind {
  /// No body (`Future<void>`).
  none,

  /// A JSON body, decoded into its Dart type.
  json,

  /// A `text/*` or XML body, returned as a `String`.
  text,

  /// Any other body, returned as a `Uint8List`.
  bytes,

  /// A sequence of items, returned as a `Stream` (see [StreamObject]). Never
  /// the kind of a single response: the operation decides.
  stream,
}

/// How a generated method takes and sends the request body of one operation.
final class _BodyPlan {
  /// The type of the `body` parameter, without `?`; null when the method
  /// takes no body.
  final String? type;

  /// Whether `body` is a required positional parameter (otherwise it is a
  /// named, nullable one).
  final bool required;

  /// Whether [type] comes from the body schema, whose model is then imported.
  final bool isTyped;

  /// Statements emitted before the Dio call (the encoding of a form body).
  final List<String> statements;

  /// The `data:` argument of the Dio call.
  final Expression? data;

  /// The `contentType:` of the call's `Options`; null leaves it to Dio.
  final Expression? contentType;

  /// Name of the `String` parameter carrying the Content-Type of an untyped
  /// body, and its default value (null makes it required).
  final String? contentTypeParam;
  final String? contentTypeDefault;

  /// Dartdoc paragraphs describing how the body is sent.
  final List<String> docs;

  /// Build warnings, completed with the operation name by the caller.
  final List<String> warnings;

  /// Whether [statements] use `jsonEncode` (`dart:convert`).
  final bool needsJsonEncode;

  /// This plan without the statements encoding the body, nor the docs
  /// describing how it is sent.
  _BodyPlan withoutEncoding() => _BodyPlan(
    type: type,
    required: required,
    isTyped: isTyped,
    data: data,
    contentType: contentType,
    contentTypeParam: contentTypeParam,
    contentTypeDefault: contentTypeDefault,
    warnings: warnings,
  );

  const _BodyPlan({
    this.type,
    this.required = false,
    this.isTyped = false,
    this.statements = const [],
    this.data,
    this.contentType,
    this.contentTypeParam,
    this.contentTypeDefault,
    this.docs = const [],
    this.warnings = const [],
    this.needsJsonEncode = false,
  });
}

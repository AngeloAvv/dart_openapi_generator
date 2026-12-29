import 'package:code_builder/code_builder.dart';

import '../generator_config.dart';
import '../model/spec_document.dart';
import '../name_registry/keyword_escaper.dart';
import '../name_registry/name_converter.dart';
import '../name_registry/service_names.dart';
import 'code_builder_emitter.dart';
import 'dio_prefix.dart';

/// Generates the [ApiClient] aggregator class from a [SpecDocument].
///
/// Returns exactly one entry: `'api_client.dart'`.
/// The barrel file (named after `outputDir`'s last path segment) is emitted
/// by [FileWriter] after it has the complete merged file map.
///
/// Usage:
/// ```dart
/// final generator = AggregatorGenerator();
/// final files = generator.generate(doc, config);
/// ```
final class AggregatorGenerator {
  /// Optional warning sink. Reserved for future use.
  final void Function(String)? onWarning;

  /// The Dart class names of the generated models: a server enum, exported
  /// from the same barrel, must not take one of them.
  final Set<String> modelClassNames;

  const AggregatorGenerator({this.onWarning, this.modelClassNames = const {}});

  /// Returns `{'api_client.dart': source}`.
  Map<String, String> generate(SpecDocument doc, GeneratorConfig config) {
    final tags = _collectSortedTags(doc);
    final services = ServiceNames.forDocument(
      doc,
      escapeKeyword(config.clientName),
    );
    return {
      'api_client.dart': emitLibrary(
        _buildLibrary(doc, tags, services, config),
      ),
    };
  }

  // ---------------------------------------------------------------------------
  // Tag collection
  // ---------------------------------------------------------------------------

  List<String> _collectSortedTags(SpecDocument doc) {
    final tagSet = <String>{};
    for (final op in doc.operations) {
      tagSet.add(op.tags.isEmpty ? 'Default' : op.tags[0]);
    }
    return tagSet.toList()..sort();
  }

  // ---------------------------------------------------------------------------
  // Library builder
  // ---------------------------------------------------------------------------

  Library _buildLibrary(
    SpecDocument doc,
    List<String> sortedTags,
    ServiceNames services,
    GeneratorConfig config,
  ) {
    final needsConvert = _needsBasicAuth(doc);
    final dio = dioPrefixFor(escapeKeyword(config.clientName));
    // A client named `Uri` hides the core class `_withoutQueryPair` calls.
    final prefixCore =
        config.clientName == 'Uri' && _needsWithoutQueryPair(doc);
    return Library((lib) {
      if (needsConvert) lib.directives.add(Directive.import('dart:convert'));
      if (prefixCore) {
        // The prefixed import replaces the implicit one, which is still used.
        lib.directives.add(Directive.import('dart:core'));
        lib.directives.add(Directive.import('dart:core', as: _corePrefix));
      }
      lib.directives.add(dioImportDirective(dio));
      for (final tag in sortedTags) {
        lib.directives.add(Directive.import(services.of(tag).fileName));
      }
      lib.body.addAll(_buildServerEnums(doc, services, config));
      lib.body.add(_buildClass(doc, sortedTags, services, config, dio));
    });
  }

  /// The prefix of `dart:core` for a client that hides one of its names.
  static const _corePrefix = 'core_';

  // ---------------------------------------------------------------------------
  // Class builder
  // ---------------------------------------------------------------------------

  Class _buildClass(
    SpecDocument doc,
    List<String> sortedTags,
    ServiceNames services,
    GeneratorConfig config,
    String dio,
  ) {
    final escaped = escapeKeyword(config.clientName);
    if (escaped != config.clientName) {
      onWarning?.call(
        'Client name "${config.clientName}" is a Dart keyword; '
        'escaped to "$escaped"',
      );
    }
    return Class((c) {
      c.docs.add('/// Generated API client for ${config.clientName}.');
      c.name = escaped;
      c.fields.add(_buildDioField(dio));
      c.fields.add(_buildBaseUrlField(doc));
      c.fields.add(_buildServersField(doc));
      for (final tag in sortedTags) {
        c.fields.add(_buildServiceField(services.of(tag)));
      }
      c.constructors.add(_buildMainConstructor(dio));
      c.methods.addAll(_buildServerMethods(doc, services, config));
      c.methods.addAll(
        _buildAuthMethods(
          doc,
          dio,
          uri: escaped == 'Uri' ? '$_corePrefix.Uri' : 'Uri',
        ),
      );
    });
  }

  // ---------------------------------------------------------------------------
  // Field builders
  // ---------------------------------------------------------------------------

  Field _buildDioField(String dio) => Field((f) {
    f.name = '_dio';
    f.type = refer(dioRef('Dio', dio));
    f.late = true;
  });

  Field _buildBaseUrlField(SpecDocument doc) => Field((f) {
    f.name = '_defaultBaseUrl';
    f.type = refer('String');
    f.static = true;
    f.modifier = FieldModifier.constant;
    f.assignment = literalString(doc.baseUrl).code;
  });

  Field _buildServersField(SpecDocument doc) => Field((f) {
    f.docs.add(
      '/// Every server of the spec, with the default value of its variables.',
    );
    f.name = 'servers';
    f.type = refer('List<String>');
    f.static = true;
    f.modifier = FieldModifier.constant;
    f.assignment =
        literalList([
          for (final server in doc.servers) literalString(server.defaultUrl),
        ]).code;
  });

  Field _buildServiceField(ServiceName service) => Field((f) {
    f.name = service.fieldName;
    f.type = refer(service.className);
    f.late = true;
    f.modifier = FieldModifier.final$;
    f.assignment = refer(service.className).call([refer('_dio')]).code;
  });

  // ---------------------------------------------------------------------------
  // Servers with variables
  // ---------------------------------------------------------------------------

  /// The Dart identifiers of the variables of [server], by variable name.
  Map<String, String> _variableNames(ServerObject server) {
    final used = <String>{};
    return {
      for (final name in server.variables.keys)
        name: _unique(toLowerCamelCase(name), used, 'value'),
    };
  }

  /// [candidate] made a valid identifier (invalid characters dropped, then a
  /// keyword escaped), or a numbered variant of it when [used] has it already.
  /// Empty or starting with a digit → prefixed with [prefix].
  String _unique(String candidate, Set<String> used, String prefix) {
    var name = candidate.replaceAll(RegExp(r'[^A-Za-z0-9_$]'), '');
    if (name.isEmpty || RegExp(r'^[0-9]').hasMatch(name)) {
      name =
          '$prefix${name.isEmpty ? '' : name[0].toUpperCase() + name.substring(1)}';
    }
    name = escapeKeyword(name);
    var unique = name;
    for (var i = 2; !used.add(unique); i++) {
      unique = '$name$i';
    }
    return unique;
  }

  /// The enum type of each variable that declares `enum`, keyed by
  /// [_variableKey]. Distinct variables get distinct types even when their
  /// names convert alike (`base-path`, `base_path`). No other generated class
  /// may take one of them.
  Map<String, String> serverEnumNames(
    SpecDocument doc,
    ServiceNames services,
    GeneratorConfig config,
  ) {
    final client = toClassIdentifier(escapeKeyword(config.clientName));
    final used = <String>{
      escapeKeyword(config.clientName),
      ...services.classNames,
      ...modelClassNames,
    };
    final names = <String, String>{};
    for (var i = 0; i < doc.servers.length; i++) {
      doc.servers[i].variables.forEach((name, variable) {
        if (variable.enumValues.isEmpty) return;
        var candidate = '${client}Server$i${toPascalCase(name)}'.replaceAll(
          RegExp(r'[^A-Za-z0-9_$]'),
          '',
        );
        var unique = candidate;
        for (var n = 2; !used.add(unique); n++) {
          unique = '$candidate$n';
        }
        names[_variableKey(i, name)] = unique;
      });
    }
    return names;
  }

  String _variableKey(int server, String variable) => '$server:$variable';

  /// Members every generated enum already has, which a constant may not take.
  static const _reservedEnumMembers = {
    'value',
    'values',
    'index',
    'name',
    'hashCode',
    'runtimeType',
    'toString',
    'noSuchMethod',
  };

  /// The constant of each of the `enum` values of [variable], in order.
  List<String> _enumConstants(ServerVariable variable) {
    final used = {..._reservedEnumMembers};
    return [
      for (final value in variable.enumValues)
        _unique(toLowerCamelCase(value), used, 'v'),
    ];
  }

  /// One enum per server variable that declares `enum`.
  List<Spec> _buildServerEnums(
    SpecDocument doc,
    ServiceNames services,
    GeneratorConfig config,
  ) {
    final enums = <Spec>[];
    final enumNames = serverEnumNames(doc, services, config);
    for (var i = 0; i < doc.servers.length; i++) {
      final server = doc.servers[i];
      server.variables.forEach((name, variable) {
        if (variable.enumValues.isEmpty) return;
        final constants = _enumConstants(variable);
        enums.add(
          Enum((e) {
            e.name = enumNames[_variableKey(i, name)];
            e.docs.add('/// Values of the `$name` variable of `servers[$i]`.');
            e.fields.add(
              Field((f) {
                f.name = 'value';
                f.type = refer('String');
                f.modifier = FieldModifier.final$;
              }),
            );
            e.constructors.add(
              Constructor((c) {
                c.constant = true;
                c.requiredParameters.add(
                  Parameter((p) {
                    p.name = 'value';
                    p.toThis = true;
                  }),
                );
              }),
            );
            for (var k = 0; k < constants.length; k++) {
              e.values.add(
                EnumValue((v) {
                  v.name = constants[k];
                  v.arguments.add(literalString(variable.enumValues[k]));
                }),
              );
            }
          }),
        );
      });
    }
    return enums;
  }

  /// `serverN()` for every server that declares variables: its URL with each
  /// variable replaceable (typed by an enum when it declares `enum`).
  List<Method> _buildServerMethods(
    SpecDocument doc,
    ServiceNames services,
    GeneratorConfig config,
  ) {
    final methods = <Method>[];
    final enumNames = serverEnumNames(doc, services, config);
    for (var i = 0; i < doc.servers.length; i++) {
      final server = doc.servers[i];
      if (server.variables.isEmpty) continue;
      final names = _variableNames(server);
      final parameters = <Parameter>[];
      final expressions = <String, String>{};
      server.variables.forEach((name, variable) {
        final dartName = names[name]!;
        final isEnum = variable.enumValues.isNotEmpty;
        final enumName = enumNames[_variableKey(i, name)] ?? 'String';
        final defaultValue =
            isEnum
                ? '$enumName.${_enumDefault(variable)}'
                : literalString(
                  variable.defaultValue,
                ).accept(DartEmitter()).toString();
        parameters.add(
          Parameter((p) {
            p.name = dartName;
            p.named = true;
            p.type = refer(enumName);
            p.defaultTo = Code(defaultValue);
          }),
        );
        expressions[name] = isEnum ? '\${$dartName.value}' : '\${$dartName}';
      });
      methods.add(
        Method((m) {
          m.docs.add('/// `servers[$i]`: `${server.url}`');
          if (server.description != null) {
            m.docs.add('///');
            for (final line in server.description!.trim().split('\n')) {
              m.docs.add('/// $line'.trimRight());
            }
          }
          m.static = true;
          m.name = 'server$i';
          m.returns = refer('String');
          m.optionalParameters.addAll(parameters);
          m.lambda = true;
          m.body = Code("'${_urlTemplate(server.url, expressions)}'");
        }),
      );
    }
    return methods;
  }

  /// [template] as the body of a single-quoted Dart string: each `{name}` with
  /// an entry in [expressions] becomes that expression, everything else is
  /// literal text and escaped. One pass over the original template, so an
  /// inserted expression is never searched for placeholders.
  String _urlTemplate(String template, Map<String, String> expressions) {
    String escape(String text) => text
        .replaceAll(r'\', r'\\')
        .replaceAll("'", r"\'")
        .replaceAll(r'$', r'\$');
    final buffer = StringBuffer();
    var last = 0;
    for (final match in RegExp(r'\{([^{}]*)\}').allMatches(template)) {
      final expression = expressions[match.group(1)];
      if (expression == null) continue;
      buffer
        ..write(escape(template.substring(last, match.start)))
        ..write(expression);
      last = match.end;
    }
    buffer.write(escape(template.substring(last)));
    return buffer.toString();
  }

  /// Name of the enum value that carries the default of [variable].
  String _enumDefault(ServerVariable variable) {
    final constants = _enumConstants(variable);
    final index = variable.enumValues.indexOf(variable.defaultValue);
    return constants[index < 0 ? 0 : index];
  }

  // ---------------------------------------------------------------------------
  // Constructor builder
  // ---------------------------------------------------------------------------

  Constructor _buildMainConstructor(String dio) {
    return Constructor((c) {
      c.optionalParameters.addAll([
        Parameter((p) {
          p.name = 'dio';
          p.type = refer('${dioRef('Dio', dio)}?');
          p.named = true;
        }),
        Parameter((p) {
          p.name = 'baseUrl';
          p.type = refer('String?');
          p.named = true;
        }),
        Parameter((p) {
          p.name = 'interceptors';
          p.type = refer('List<${dioRef('Interceptor', dio)}>?');
          p.named = true;
        }),
        Parameter((p) {
          p.name = 'connectTimeout';
          p.type = refer('Duration');
          p.named = true;
          p.defaultTo = Code('const Duration(seconds: 30)');
        }),
        Parameter((p) {
          p.name = 'receiveTimeout';
          p.type = refer('Duration');
          p.named = true;
          p.defaultTo = Code('const Duration(seconds: 30)');
        }),
      ]);
      c.body = Code(
        dioTemplate('''
_dio = dio ??
    {dio.Dio}({dio.BaseOptions}(
      baseUrl: baseUrl ?? _defaultBaseUrl,
      connectTimeout: connectTimeout,
      receiveTimeout: receiveTimeout,
    ));
if (interceptors != null) {
  _dio.interceptors.addAll(interceptors);
}''', dio),
      );
    });
  }

  // ---------------------------------------------------------------------------
  // Auth method builders
  // ---------------------------------------------------------------------------

  bool _needsBasicAuth(SpecDocument doc) {
    return doc.securitySchemes.values.any(
      (s) => s.type == 'http' && s.scheme?.toLowerCase() == 'basic',
    );
  }

  bool _needsWithoutQueryPair(SpecDocument doc) => doc.securitySchemes.values
      .any((s) => s.type == 'apiKey' && s.location == 'query');

  List<Method> _buildAuthMethods(
    SpecDocument doc,
    String dio, {
    required String uri,
  }) {
    if (doc.securitySchemes.isEmpty) return [];
    final methods = <Method>[];
    final emitted = <String>{};
    for (final scheme in doc.securitySchemes.values) {
      if (scheme.type == 'http' && scheme.scheme?.toLowerCase() == 'bearer') {
        if (emitted.add('bearer')) {
          methods.add(_buildBearerMethod(scheme.name, dio));
        }
      } else if (scheme.type == 'http' &&
          scheme.scheme?.toLowerCase() == 'basic') {
        if (emitted.add('basic')) {
          methods.add(_buildBasicAuthMethod(scheme.name, dio));
        }
      } else if (scheme.type == 'apiKey' && scheme.location == 'header') {
        if (emitted.add('apiKeyHeader')) {
          methods.add(
            _buildApiKeyHeaderMethod(
              scheme.name,
              scheme.paramName ?? 'X-Api-Key',
              dio,
            ),
          );
        }
      } else if (scheme.type == 'apiKey' && scheme.location == 'query') {
        if (emitted.add('apiKeyQuery')) {
          methods.add(
            _buildApiKeyQueryMethod(
              scheme.name,
              scheme.paramName ?? 'api_key',
              dio,
            ),
          );
        }
      } else if (scheme.type == 'oauth2' || scheme.type == 'openIdConnect') {
        if (emitted.add('oauth2')) {
          methods.add(_buildOAuth2Method(scheme.name, dio));
        }
      } else {
        onWarning?.call(
          'Unknown or unsupported auth scheme type "${scheme.type}" '
          '(scheme: "${scheme.scheme}", location: "${scheme.location}") — '
          'no auth helper generated for "${scheme.name}"',
        );
      }
    }
    if (methods.isNotEmpty) methods.add(_buildRequiresMethod(dio));
    if (emitted.contains('oauth2')) methods.add(_buildScopesMethod(dio));
    if (emitted.contains('apiKeyQuery')) {
      methods.add(_buildWithoutQueryPairMethod(uri));
    }
    return methods;
  }

  /// The check every auth interceptor makes: does the operation being sent
  /// require [scheme]? The requirements are the `security` entry of the
  /// request's `extra`, written by the service of the operation. A request
  /// that carries none (public operation, or not sent by a generated service)
  /// gets no credentials.
  Method _buildRequiresMethod(String dio) => Method((m) {
    m.docs.add(
      '/// Whether the operation behind [options] requires the security scheme '
      '[scheme].',
    );
    m.static = true;
    m.name = '_requires';
    m.returns = refer('bool');
    m.requiredParameters.addAll([
      Parameter((p) {
        p.name = 'options';
        p.type = refer(dioRef('RequestOptions', dio));
      }),
      Parameter((p) {
        p.name = 'scheme';
        p.type = refer('String');
      }),
    ]);
    m.body = Code(r'''final security = options.extra['security'];
    return security is List &&
        security.any(
          (requirement) => requirement is Map && requirement.containsKey(scheme),
        );''');
  });

  Method _buildBearerMethod(String schemeName, String dio) => Method((m) {
    m.docs.add(
      '/// Returns an [${dioRef('Interceptor', dio)}] that adds a Bearer token to the requests of the\n'
      '/// operations that require the security scheme [scheme].',
    );
    m.static = true;
    m.lambda = true;
    m.name = 'bearerAuth';
    m.returns = refer(dioRef('Interceptor', dio));
    m.requiredParameters.add(
      Parameter((p) {
        p.name = 'token';
        p.type = refer('String');
      }),
    );
    m.optionalParameters.add(_schemeParameter(schemeName));
    m.body = Code(
      dioTemplate(r"""{dio.InterceptorsWrapper}(
    onRequest: ({dio.RequestOptions} options, {dio.RequestInterceptorHandler} handler) {
      if (_requires(options, scheme)) {
        options.headers['Authorization'] = 'Bearer $token';
      }
      handler.next(options);
    },
  )""", dio),
    );
  });

  /// The scopes the operation behind `options` requires of a scheme: the union
  /// of the scopes of every requirement that names it.
  Method _buildScopesMethod(String dio) => Method((m) {
    m.docs.add(
      '/// The scopes the operation behind [options] requires of the security\n'
      '/// scheme [scheme], across all its alternative requirements.',
    );
    m.static = true;
    m.name = '_scopes';
    m.returns = refer('List<String>');
    m.requiredParameters.addAll([
      Parameter((p) {
        p.name = 'options';
        p.type = refer(dioRef('RequestOptions', dio));
      }),
      Parameter((p) {
        p.name = 'scheme';
        p.type = refer('String');
      }),
    ]);
    m.body = Code(r'''final security = options.extra['security'];
    final scopes = <String>[];
    if (security is List) {
      for (final requirement in security) {
        final required = requirement is Map ? requirement[scheme] : null;
        if (required is List) {
          for (final scope in required) {
            if (!scopes.contains(scope)) scopes.add(scope as String);
          }
        }
      }
    }
    return scopes;''');
  });

  Method _buildOAuth2Method(String schemeName, String dio) => Method((m) {
    m.docs.add(
      '/// Returns an [${dioRef('Interceptor', dio)}] that adds a Bearer token, obtained from\n'
      '/// [tokenProvider], to the requests of the operations that require the\n'
      '/// security scheme [scheme] (an `oauth2` or `openIdConnect` one).\n'
      '///\n'
      '/// [tokenProvider] is called for every such request, so it can refresh an\n'
      '/// expired token. It receives the scopes the operation requires. If it\n'
      '/// throws, the request is not sent: the generated methods throw an\n'
      '/// `ApiTransportException` of kind `unknown`, whose `cause` is a\n'
      '/// [${dioRef('DioException', dio)}] carrying the error. Obtaining the token (login\n'
      '/// flows) is up to you.',
    );
    m.static = true;
    m.lambda = true;
    m.name = 'oauth2Auth';
    m.returns = refer(dioRef('Interceptor', dio));
    m.requiredParameters.add(
      Parameter((p) {
        p.name = 'tokenProvider';
        p.type = refer('Future<String> Function(List<String> scopes)');
      }),
    );
    m.optionalParameters.add(_schemeParameter(schemeName));
    m.body = Code('''${dioRef('InterceptorsWrapper', dio)}(
    onRequest: (${dioRef('RequestOptions', dio)} options, ${dioRef('RequestInterceptorHandler', dio)} handler) async {
      if (_requires(options, scheme)) {
        try {
          final token = await tokenProvider(_scopes(options, scheme));
          options.headers['Authorization'] = 'Bearer \$token';
        } catch (error, stackTrace) {
          handler.reject(
            ${dioRef('DioException', dio)}(
              requestOptions: options,
              error: error,
              stackTrace: stackTrace,
            ),
          );
          return;
        }
      }
      handler.next(options);
    },
  )''');
  });

  Method _buildApiKeyHeaderMethod(
    String schemeName,
    String defaultHeaderName,
    String dio,
  ) => Method((m) {
    m.docs.add(
      '/// Returns an [${dioRef('Interceptor', dio)}] that adds an API key header to the requests of\n'
      '/// the operations that require the security scheme [scheme].',
    );
    m.static = true;
    m.lambda = true;
    m.name = 'apiKeyAuth';
    m.returns = refer(dioRef('Interceptor', dio));
    m.requiredParameters.add(
      Parameter((p) {
        p.name = 'apiKey';
        p.type = refer('String');
      }),
    );
    m.optionalParameters.add(
      Parameter((p) {
        p.name = 'headerName';
        p.type = refer('String');
        p.named = true;
        p.defaultTo = Code("'$defaultHeaderName'");
      }),
    );
    m.optionalParameters.add(_schemeParameter(schemeName));
    m.body = Code(
      dioTemplate(r"""{dio.InterceptorsWrapper}(
    onRequest: ({dio.RequestOptions} options, {dio.RequestInterceptorHandler} handler) {
      if (_requires(options, scheme)) {
        options.headers[headerName] = apiKey;
      }
      handler.next(options);
    },
  )""", dio),
    );
  });

  Method _buildApiKeyQueryMethod(
    String schemeName,
    String defaultParamName,
    String dio,
  ) => Method((m) {
    m.docs.add(
      '/// Returns an [${dioRef('Interceptor', dio)}] that adds an API key query parameter to the\n'
      '/// requests of the operations that require the security scheme [scheme].',
    );
    m.static = true;
    m.lambda = true;
    m.name = 'apiKeyQueryAuth';
    m.returns = refer(dioRef('Interceptor', dio));
    m.requiredParameters.add(
      Parameter((p) {
        p.name = 'apiKey';
        p.type = refer('String');
      }),
    );
    m.optionalParameters.add(
      Parameter((p) {
        p.name = 'paramName';
        p.type = refer('String');
        p.named = true;
        p.defaultTo = Code("'$defaultParamName'");
      }),
    );
    m.optionalParameters.add(_schemeParameter(schemeName));
    m.body = Code(
      dioTemplate(r"""{dio.InterceptorsWrapper}(
    onRequest: ({dio.RequestOptions} options, {dio.RequestInterceptorHandler} handler) {
      if (_requires(options, scheme)) {
        // The fragment is never sent, and Dio would append the key to it.
        options.path = _withoutQueryPair(options.path.split('#').first, paramName);
        options.queryParameters[paramName] = apiKey;
      }
      handler.next(options);
    },
  )""", dio),
    );
  });

  /// An `allowReserved` parameter is written into the request path, where it
  /// could send a second value next to the query API key.
  Method _buildWithoutQueryPairMethod(String uri) => Method((m) {
    m.docs.add(
      '/// [path] without the query pairs whose decoded name is [name].',
    );
    m.static = true;
    m.name = '_withoutQueryPair';
    m.returns = refer('String');
    m.requiredParameters.addAll([
      Parameter((p) {
        p.name = 'path';
        p.type = refer('String');
      }),
      Parameter((p) {
        p.name = 'name';
        p.type = refer('String');
      }),
    ]);
    m.body = Code(
      r'''final start = path.indexOf('?');
    if (start < 0) return path;
    bool isNamed(String pair) {
      try {
        return {Uri}.decodeQueryComponent(pair.split('=').first) == name;
      } catch (_) {
        // A malformed escape names no parameter.
        return false;
      }
    }

    final pairs = path.substring(start + 1).split('&');
    if (!pairs.any(isNamed)) return path;
    final kept = pairs.where((p) => p.isNotEmpty && !isNamed(p)).join('&');
    return path.substring(0, start) + (kept.isEmpty ? '' : '?$kept');'''
          .replaceFirst('{Uri}', uri),
    );
  });

  Method _buildBasicAuthMethod(String schemeName, String dio) => Method((m) {
    m.docs.add(
      '/// Returns an [${dioRef('Interceptor', dio)}] that adds HTTP Basic auth to the requests of the\n'
      '/// operations that require the security scheme [scheme].',
    );
    m.static = true;
    m.lambda = true;
    m.name = 'basicAuth';
    m.returns = refer(dioRef('Interceptor', dio));
    m.requiredParameters.addAll([
      Parameter((p) {
        p.name = 'username';
        p.type = refer('String');
      }),
      Parameter((p) {
        p.name = 'password';
        p.type = refer('String');
      }),
    ]);
    m.optionalParameters.add(_schemeParameter(schemeName));
    m.body = Code(
      dioTemplate(r"""{dio.InterceptorsWrapper}(
    onRequest: ({dio.RequestOptions} options, {dio.RequestInterceptorHandler} handler) {
      if (_requires(options, scheme)) {
        final credentials = base64.encode(utf8.encode('$username:$password'));
        options.headers['Authorization'] = 'Basic $credentials';
      }
      handler.next(options);
    },
  )""", dio),
    );
  });

  /// The `scheme` parameter every helper takes: the name of the security
  /// scheme it serves, defaulting to the one declared in the spec.
  Parameter _schemeParameter(String schemeName) => Parameter((p) {
    p.name = 'scheme';
    p.type = refer('String');
    p.named = true;
    p.defaultTo = literalString(schemeName).code;
  });
}

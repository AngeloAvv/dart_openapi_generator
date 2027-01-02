import 'package:code_builder/code_builder.dart';

import '../generator_config.dart';
import '../http_client_type.dart';
import '../model/spec_document.dart';
import '../name_registry/keyword_escaper.dart';
import '../name_registry/name_converter.dart';
import '../name_registry/service_names.dart';
import 'code_builder_emitter.dart';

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
    return Library((lib) {
      if (needsConvert) lib.directives.add(Directive.import('dart:convert'));
      lib.directives.add(Directive.import('api_transport.dart'));
      lib.directives.add(
        Directive.import('${config.httpClient.name}_transport.dart'),
      );
      for (final tag in sortedTags) {
        lib.directives.add(Directive.import(services.of(tag).fileName));
      }
      lib.body.addAll(_buildServerEnums(doc, services, config));
      lib.body.add(_buildClass(doc, sortedTags, services, config));
    });
  }

  // ---------------------------------------------------------------------------
  // Class builder
  // ---------------------------------------------------------------------------

  Class _buildClass(
    SpecDocument doc,
    List<String> sortedTags,
    ServiceNames services,
    GeneratorConfig config,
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
      c.fields.add(_buildTransportField());
      c.fields.add(_buildBaseUrlField(doc));
      c.fields.add(_buildServersField(doc));
      for (final tag in sortedTags) {
        c.fields.add(_buildServiceField(services.of(tag)));
      }
      c.constructors.add(_buildMainConstructor(config));
      c.methods.addAll(_buildServerMethods(doc, services, config));
      c.methods.addAll(_buildAuthMethods(doc));
    });
  }

  // ---------------------------------------------------------------------------
  // Field builders
  // ---------------------------------------------------------------------------

  Field _buildTransportField() => Field((f) {
    f.name = '_transport';
    f.type = refer('ApiTransport');
    f.modifier = FieldModifier.final$;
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
    f.assignment = refer(service.className).call([refer('_transport')]).code;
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

  Constructor _buildMainConstructor(GeneratorConfig config) {
    return Constructor((c) {
      c.optionalParameters.addAll([
        Parameter((p) {
          p.name = 'transport';
          p.type = refer('ApiTransport?');
          p.named = true;
        }),
        Parameter((p) {
          p.name = 'baseUrl';
          p.type = refer('String?');
          p.named = true;
        }),
        Parameter((p) {
          p.name = 'interceptors';
          p.type = refer('List<ApiInterceptor>?');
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
      c.docs.addAll([
        '/// Sends the requests through [transport], or else through one of its own,',
        '/// which is what [baseUrl] and the timeouts are for. The [interceptors] see',
        '/// them first.',
      ]);
      c.initializers.add(
        Code('''
_transport = ApiTransport.intercepted(
  transport ?? ${switch (config.httpClient) {
          HttpClientType.dio => 'DioTransport',
          HttpClientType.http => 'HttpTransport',
        }}.create(
    baseUrl: baseUrl ?? _defaultBaseUrl,
    connectTimeout: connectTimeout,
    receiveTimeout: receiveTimeout,
  ),
  interceptors ?? const [],
)'''),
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

  List<Method> _buildAuthMethods(SpecDocument doc) {
    if (doc.securitySchemes.isEmpty) return [];
    final methods = <Method>[];
    final emitted = <String>{};
    for (final scheme in doc.securitySchemes.values) {
      if (scheme.type == 'http' && scheme.scheme?.toLowerCase() == 'bearer') {
        if (emitted.add('bearer')) {
          methods.add(_buildBearerMethod(scheme.name));
        }
      } else if (scheme.type == 'http' &&
          scheme.scheme?.toLowerCase() == 'basic') {
        if (emitted.add('basic')) {
          methods.add(_buildBasicAuthMethod(scheme.name));
        }
      } else if (scheme.type == 'apiKey' && scheme.location == 'header') {
        if (emitted.add('apiKeyHeader')) {
          methods.add(
            _buildApiKeyHeaderMethod(
              scheme.name,
              scheme.paramName ?? 'X-Api-Key',
            ),
          );
        }
      } else if (scheme.type == 'apiKey' && scheme.location == 'query') {
        if (emitted.add('apiKeyQuery')) {
          methods.add(
            _buildApiKeyQueryMethod(scheme.name, scheme.paramName ?? 'api_key'),
          );
        }
      } else if (scheme.type == 'oauth2' || scheme.type == 'openIdConnect') {
        if (emitted.add('oauth2')) {
          methods.add(_buildOAuth2Method(scheme.name));
        }
      } else {
        onWarning?.call(
          'Unknown or unsupported auth scheme type "${scheme.type}" '
          '(scheme: "${scheme.scheme}", location: "${scheme.location}") — '
          'no auth helper generated for "${scheme.name}"',
        );
      }
    }
    return methods;
  }

  static const _hasAuthorization = "request.header('Authorization') != null";

  static const _keepsAuthorization = [
    '///',
    '/// An `Authorization` header already on the request is kept: the one the',
    '/// caller passes, or the one of an interceptor before this one.',
  ];

  /// A helper returning an interceptor that [change]s, on its way, the
  /// `request` of every operation that requires `scheme`. The requirements are
  /// the `security` entry of the request's `extra`, written by the service of
  /// the operation: a request that carries none gets no credentials.
  Method _authMethod(
    String name, {
    required String adds,
    required String schemeName,
    required List<Parameter> parameters,
    required String change,
    List<String> docs = const [],
    List<Parameter> options = const [],
    bool isAsync = false,
    String? keeps,
  }) => Method((m) {
    m.docs.addAll([
      '/// Returns an [ApiInterceptor] that adds $adds to the requests',
      '/// of the operations that require the security scheme [scheme].',
      ...docs,
    ]);
    m.static = true;
    m.lambda = true;
    m.name = name;
    m.returns = refer('ApiInterceptor');
    m.requiredParameters.addAll(parameters);
    m.optionalParameters.addAll([...options, _schemeParameter(schemeName)]);
    m.body = Code(
      'ApiInterceptor.from((request, next) ${isAsync ? 'async ' : ''}{ '
      '${keeps == null ? 'if (!request.requires(scheme)) return next(request);' : 'if (!request.requires(scheme) || $keeps) { return next(request); }'}'
      '\n$change })',
    );
  });

  Parameter _parameter(String name, [String type = 'String']) => Parameter((p) {
    p.name = name;
    p.type = refer(type);
  });

  Parameter _option(String name, String value) => Parameter((p) {
    p.name = name;
    p.type = refer('String');
    p.named = true;
    p.defaultTo = Code("'$value'");
  });

  Method _buildBearerMethod(String schemeName) => _authMethod(
    'bearerAuth',
    adds: 'a Bearer token',
    schemeName: schemeName,
    parameters: [_parameter('token')],
    docs: _keepsAuthorization,
    keeps: _hasAuthorization,
    change:
        r"return next(request.withHeader('Authorization', 'Bearer $token'));",
  );

  Method _buildOAuth2Method(String schemeName) => _authMethod(
    'oauth2Auth',
    adds: 'a Bearer token',
    schemeName: schemeName,
    docs: const [
      '///',
      '/// [tokenProvider] is called for every such request, so it can refresh an',
      '/// expired token. It receives the scopes the operation requires. If it',
      '/// throws, the request is not sent: the generated methods throw an',
      '/// `ApiTransportException` of kind `unknown`, whose `cause` is the error.',
      '/// Obtaining the token (login flows) is up to you.',
      ..._keepsAuthorization,
    ],
    keeps: _hasAuthorization,
    parameters: [
      _parameter(
        'tokenProvider',
        'Future<String> Function(List<String> scopes)',
      ),
    ],
    isAsync: true,
    change: r"""final token = await tokenProvider(request.scopesOf(scheme));
      return next(request.withHeader('Authorization', 'Bearer $token'));""",
  );

  Method _buildApiKeyHeaderMethod(
    String schemeName,
    String defaultHeaderName,
  ) => _authMethod(
    'apiKeyAuth',
    adds: 'an API key header',
    schemeName: schemeName,
    parameters: [_parameter('apiKey')],
    options: [_option('headerName', defaultHeaderName)],
    docs: const [
      '///',
      '/// When [headerName] is `Authorization`, one already on the request is',
      '/// kept.',
    ],
    keeps: "headerName.toLowerCase() == 'authorization' && $_hasAuthorization",
    change: 'return next(request.withHeader(headerName, apiKey));',
  );

  Method _buildApiKeyQueryMethod(String schemeName, String defaultParamName) =>
      _authMethod(
        'apiKeyQueryAuth',
        adds: 'an API key query parameter',
        schemeName: schemeName,
        parameters: [_parameter('apiKey')],
        options: [_option('paramName', defaultParamName)],
        change: 'return next(request.withQueryParameter(paramName, apiKey));',
      );

  Method _buildBasicAuthMethod(String schemeName) => _authMethod(
    'basicAuth',
    adds: 'HTTP Basic auth',
    schemeName: schemeName,
    parameters: [_parameter('username'), _parameter('password')],
    docs: _keepsAuthorization,
    keeps: _hasAuthorization,
    change:
        r"""final credentials = base64.encode(utf8.encode('$username:$password'));
      return next(request.withHeader('Authorization', 'Basic $credentials'));""",
  );

  /// The `scheme` parameter every helper takes: the name of the security
  /// scheme it serves, defaulting to the one declared in the spec.
  Parameter _schemeParameter(String schemeName) => Parameter((p) {
    p.name = 'scheme';
    p.type = refer('String');
    p.named = true;
    p.defaultTo = literalString(schemeName).code;
  });
}

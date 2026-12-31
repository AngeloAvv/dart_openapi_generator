import 'package:code_builder/code_builder.dart';

/// Builds: `if (condition) { then } [else { otherwise }]`
Block ifStatement(
  Expression condition, {
  required Block then,
  Block? otherwise,
}) => Block((b) {
  b.statements.addAll([
    Code('if'),
    condition.parenthesized.code,
    Code('{'),
    ...then.statements,
    Code('}'),
    if (otherwise != null) ...[
      Code('else {'),
      ...otherwise.statements,
      Code('}'),
    ],
  ]);
});

/// Builds: `for (var $variable = 0; $variable < upper; $variable++) { body }`
Block forIndexStatement(
  String variable,
  Expression upper, {
  required Block body,
}) => Block((b) {
  b.statements.addAll([
    Code('for (var $variable = 0; '),
    refer(variable).lessThan(upper).code,
    Code('; $variable++) {'),
    ...body.statements,
    Code('}'),
  ]);
});

/// Builds: `for (final $variable in iterable) { body }`
Block forEachStatement(
  String variable,
  Expression iterable, {
  required Block body,
}) => Block((b) {
  b.statements.addAll([
    Code('for (final $variable in '),
    iterable.code,
    Code(') {'),
    ...body.statements,
    Code('}'),
  ]);
});

/// Builds: `switch (condition) { case1 => result1, ..., [_ => otherwise] }`
Expression returnSwitch(
  Expression condition, {
  required Iterable<(Expression, Expression)> cases,
  Expression? otherwise,
}) => CodeExpression(
  Block((b) {
    b.statements.addAll([
      Code('switch'),
      condition.parenthesized.code,
      Code('{'),
      for (final c in cases) ...[c.$1.arrowReturn(c.$2).code, Code(',')],
      if (otherwise != null) ...[
        refer('_').arrowReturn(otherwise).code,
        Code(','),
      ],
      Code('}'),
    ]);
  }),
);

extension ExpressionHelpers on Expression {
  /// Emits `this => result`.
  Expression arrowReturn(Expression result) =>
      CodeExpression(Block.of([code, Code('=>'), result.code]));
}

/// [value] as a single-quoted Dart string literal, escaping everything that
/// would otherwise be read as code: quotes, backslashes and `$`.
///
/// Unlike [literalString], safe for any string coming from the spec.
String dartStringLiteral(String value) {
  final escaped = value
      .replaceAll(r'\', r'\\')
      .replaceAll("'", r"\'")
      .replaceAll(r'$', r'\$')
      .replaceAll('\n', r'\n')
      .replaceAll('\r', r'\r');
  return "'$escaped'";
}

/// The `@Deprecated` annotation of what the spec marks `deprecated`, with the
/// first paragraph of [description], or else of [summary], on one line.
Expression deprecatedAnnotation(String? description, {String? summary}) {
  String paragraph(String? text) => (text ?? '')
      .replaceAll(RegExp(r'\r\n?'), '\n')
      .trim()
      .split(RegExp(r'\n\s*\n'))
      .first
      .replaceAll(RegExp(r'\s+'), ' ');
  var message = paragraph(description);
  if (message.isEmpty) message = paragraph(summary);
  if (message.isEmpty) message = 'Deprecated in the API specification.';
  return refer('Deprecated(${dartStringLiteral(message)})');
}

/// Turns free-form spec [text] into dartdoc lines: every line of [text] gets
/// the `///` prefix, so a description with line breaks cannot leave bare text
/// in the generated file. Blank lines become a bare `///`.
List<String> docLines(String text) => [
  for (final line in text.split(RegExp(r'\r\n|\r|\n')))
    line.trimRight().isEmpty ? '///' : '/// ${line.trimRight()}',
];

/// Decodes a JSON integer, also when written with a zero fraction (`1.0`), as
/// JSON Schema allows. 2^63 is the first double an `int` cannot hold.
Method intFromJsonMethod() => Method((m) {
  m.name = '_intFromJson';
  m.returns = refer('int');
  m.requiredParameters.add(
    Parameter((p) {
      p.name = 'json';
      p.type = refer('Object?');
    }),
  );
  m.lambda = true;
  m.body = const Code(
    'json is double && json == json.truncateToDouble() && '
    'json >= -9223372036854775808.0 && json < 9223372036854775808.0 '
    '? json.toInt() : json as int',
  );
});

/// Removes the `null` map entries of a JSON value, at any depth: a form or a
/// query string cannot carry them.
Method withoutNullsMethod() => Method((m) {
  m.name = '_withoutNulls';
  m.returns = refer('Object?');
  m.requiredParameters.add(
    Parameter((p) {
      p.name = 'json';
      p.type = refer('Object?');
    }),
  );
  m.lambda = true;
  m.body = const Code(
    'switch (json) { '
    'Map<String, dynamic>() => <String, dynamic>{'
    'for (final e in json.entries) '
    'if (e.value != null) e.key: _withoutNulls(e.value)}, '
    // The map of a union has dynamic keys.
    'Map<dynamic, dynamic>() => {'
    'for (final e in json.entries) '
    'if (e.value != null) e.key: _withoutNulls(e.value)}, '
    'List<dynamic>() => [for (final e in json) _withoutNulls(e)], '
    '_ => json }',
  );
});

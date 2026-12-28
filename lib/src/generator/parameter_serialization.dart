import '../model/spec_document.dart';

/// The `style` values of the OpenAPI Parameter Object.
enum ParameterStyle {
  matrix,
  label,
  form,
  simple,
  spaceDelimited,
  pipeDelimited,
  deepObject;

  static ParameterStyle? parse(String? name) {
    for (final style in values) {
      if (style.name == name) return style;
    }
    return null;
  }
}

/// What a parameter value looks like once typed, as far as serialization is
/// concerned.
enum ParameterValueKind { primitive, array, object }

/// How one parameter is serialized: its [style] and [explode] with the
/// defaults of the specification applied, and the [kind] of its value.
///
/// Defaults: `form` (exploded) for `query` and `cookie` parameters, `simple`
/// (not exploded) for `path` and `header` ones. A style that cannot express
/// the [kind] of the value falls back to the default one and reports it
/// through the `onWarning` callback of [resolve].
final class ParameterSerialization {
  final ParameterStyle style;
  final bool explode;
  final ParameterValueKind kind;

  const ParameterSerialization(this.style, this.explode, this.kind);

  /// Resolves the serialization of [parameter], whose value is a [kind].
  factory ParameterSerialization.resolve(
    ParameterObject parameter,
    ParameterValueKind kind, {
    void Function(String message)? onWarning,
  }) {
    final fallback = switch (parameter.location) {
      'path' || 'header' => ParameterStyle.simple,
      _ => ParameterStyle.form,
    };
    var style = ParameterStyle.parse(parameter.style) ?? fallback;
    if (parameter.style != null &&
        ParameterStyle.parse(parameter.style) == null) {
      onWarning?.call(
        'Parameter "${parameter.name}": unknown style "${parameter.style}"; '
        'using "${fallback.name}".',
      );
    }

    // A cookie is always written in the `form` style.
    if (parameter.location == 'cookie' && style != ParameterStyle.form) {
      onWarning?.call(
        'Parameter "${parameter.name}": style "${style.name}" does not apply '
        'to cookie parameters; using "form".',
      );
      return ParameterSerialization(
        ParameterStyle.form,
        parameter.explode ?? true,
        kind,
      );
    }

    // `matrix`, `label` and `simple` only exist for path and header values.
    if (parameter.location == 'query' &&
        (style == ParameterStyle.matrix ||
            style == ParameterStyle.label ||
            style == ParameterStyle.simple)) {
      onWarning?.call(
        'Parameter "${parameter.name}": style "${style.name}" does not apply '
        'to query parameters; using "form".',
      );
      return ParameterSerialization(ParameterStyle.form, true, kind);
    }

    // A path value is `matrix`, `label` or `simple`, a header one `simple`.
    final applies = switch (parameter.location) {
      'path' =>
        style == ParameterStyle.matrix ||
            style == ParameterStyle.label ||
            style == ParameterStyle.simple,
      'header' => style == ParameterStyle.simple,
      _ => true,
    };
    if (!applies) {
      onWarning?.call(
        'Parameter "${parameter.name}": style "${style.name}" does not apply '
        'to ${parameter.location} parameters; using "simple".',
      );
      return ParameterSerialization(
        ParameterStyle.simple,
        parameter.explode ?? false,
        kind,
      );
    }

    final supported = switch (style) {
      ParameterStyle.spaceDelimited ||
      ParameterStyle.pipeDelimited => kind == ParameterValueKind.array,
      ParameterStyle.deepObject => kind == ParameterValueKind.object,
      _ => true,
    };
    // A delimited array or a deep object is meaningless on a scalar, which the
    // specification serializes the same way whatever the style.
    if (!supported && kind != ParameterValueKind.primitive) {
      onWarning?.call(
        'Parameter "${parameter.name}": style "${style.name}" does not apply '
        'to ${kind.name} values; using "${fallback.name}".',
      );
    }
    if (!supported) style = fallback;

    return ParameterSerialization(
      style,
      parameter.explode ?? style == ParameterStyle.form,
      kind,
    );
  }
}

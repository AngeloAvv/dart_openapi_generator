part of 'service_generator.dart';

/// The generated method (`UsersApi.getUser`) of each operation a link can
/// name, by `operationId` and by location.
typedef _LinkTargets =
    ({Map<String, String> byId, Map<String, String> byLocation});

/// Stands for a space inside a code span while a line is wrapped.
const _codeSpace = '\u0000';

/// The documentation of the `links` of the responses.
extension _Links on ServiceGenerator {
  _LinkTargets _linkTargets(
    Map<String, List<OperationItem>> tagGroups,
    ServiceNames services,
  ) {
    final byId = <String, String>{};
    final byLocation = <String, String>{};
    for (final MapEntry(key: tag, value: ops) in tagGroups.entries) {
      final className = services.of(tag).className;
      final variants = [for (final op in ops) ..._methodVariants(op)];
      final names = _allocateMethodNames(variants);
      for (final op in ops) {
        final method = '$className.${names[op]}';
        for (final location in op.locations) {
          byLocation.putIfAbsent(location, () => method);
        }
        if (op.operationId case final id?) byId.putIfAbsent(id, () => method);
      }
    }
    return (byId: byId, byLocation: byLocation);
  }

  /// One list item per link of the responses of [op], or nothing.
  List<String> _linkDocs(OperationItem op, _LinkTargets targets) {
    final items = [
      for (final response in op.responses.values)
        for (final link in response.links)
          _linkLine(link, response.statusCode, targets),
    ];
    if (items.isEmpty) return const [];
    return [
      '///',
      '/// Links:',
      for (final item in items)
        for (final (i, line) in _wrapDoc(item).indexed)
          '///${i == 0 ? ' -' : '  '} ${line.replaceAll(_codeSpace, ' ')}',
    ];
  }

  String _linkLine(LinkObject link, String status, _LinkTargets targets) {
    // The value as written, on one line: line breaks and tabs are escaped, the
    // delimiter is longer than any run of backticks, and the spaces are
    // restored once the text is wrapped.
    String code(Object? value) {
      final text =
          value is String &&
                  !RegExp(r'[\x00-\x1f\x7f\u0085\u2028\u2029]').hasMatch(value)
              ? value
              : jsonEncode(value, toEncodable: (v) => '$v');
      final longest = RegExp(
        '`+',
      ).allMatches(text).fold(0, (n, m) => max(n, m.end - m.start));
      final ticks = '`' * (longest + 1);
      final pad = text.startsWith('`') || text.endsWith('`') ? ' ' : '';
      return '$ticks$pad$text$pad$ticks'.replaceAll(' ', _codeSpace);
    }

    final target =
        targets.byId[link.operationId] ??
        targets.byLocation[link.target] ??
        link.operationId ??
        link.operationRef;
    final values = [
      for (final MapEntry(:key, :value) in link.parameters.entries)
        '${code(key)} = ${code(value)}',
      if (link.hasRequestBody) 'the body = ${code(link.requestBody)}',
    ];
    final description = (link.description ?? '').trim().replaceAll(
      RegExp(r'\s+'),
      ' ',
    );
    return [
      '${code(link.name)} (${code(status)}):',
      if (target != null)
        'call ${code(target)}'
            '${values.isEmpty ? '' : ' with ${values.join(', ')}'}.',
      if (description.isNotEmpty) description,
    ].join(' ');
  }
}

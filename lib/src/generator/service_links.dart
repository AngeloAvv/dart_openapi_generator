part of 'service_generator.dart';

/// The generated method (`UsersApi.getUser`) of each operation a link can
/// name, by `operationId` and by path and method.
typedef _LinkTargets =
    ({Map<String, String> byId, Map<(String, String), String> byPath});

/// The documentation of the `links` of the responses.
extension _Links on ServiceGenerator {
  _LinkTargets _linkTargets(
    Map<String, List<OperationItem>> tagGroups,
    ServiceNames services,
  ) {
    final byId = <String, String>{};
    final byPath = <(String, String), String>{};
    for (final MapEntry(key: tag, value: ops) in tagGroups.entries) {
      final className = services.of(tag).className;
      final variants = [for (final op in ops) ..._methodVariants(op)];
      final names = _allocateMethodNames(variants);
      for (final op in ops) {
        final method = '$className.${names[op]}';
        byPath[(op.path, op.method.toLowerCase())] = method;
        if (op.operationId case final id?) byId.putIfAbsent(id, () => method);
      }
    }
    return (byId: byId, byPath: byPath);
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
          i == 0 ? '/// - $line' : '///   $line',
    ];
  }

  String _linkLine(LinkObject link, String status, _LinkTargets targets) {
    // On one line, and without what would end the code span.
    String code(Object? value) =>
        '`${'$value'.replaceAll(RegExp(r'\s+'), ' ').replaceAll('`', "'")}`';

    final target =
        targets.byId[link.operationId] ??
        targets.byPath[link.target] ??
        link.operationId ??
        link.operationRef;
    final values = [
      for (final MapEntry(:key, :value) in link.parameters.entries)
        '${code(key)} = ${code(value)}',
      if (link.requestBody case final body?) 'the body = ${code(body)}',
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

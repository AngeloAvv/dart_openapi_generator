import '../model/spec_document.dart';

/// Parses a raw `servers` array into [ServerObject]s.
///
/// Entries without a string `url` are skipped; a variable without a string
/// `default` is left out, so its placeholder stays in the URL.
List<ServerObject> parseServers(Object? raw) {
  if (raw is! List) return const [];
  final servers = <ServerObject>[];
  for (final entry in raw) {
    if (entry is! Map || entry['url'] is! String) continue;
    final variables = <String, ServerVariable>{};
    final rawVariables = entry['variables'];
    if (rawVariables is Map) {
      rawVariables.forEach((name, value) {
        if (value is! Map || value['default'] is! String) return;
        final defaultValue = value['default'] as String;
        final enumValues = [
          for (final v in value['enum'] as List? ?? const []) v.toString(),
        ];
        variables[name.toString()] = ServerVariable(
          defaultValue: defaultValue,
          // The default must be one of the enum values; keep it usable if not.
          enumValues:
              enumValues.isEmpty || enumValues.contains(defaultValue)
                  ? enumValues
                  : [defaultValue, ...enumValues],
          description: value['description'] as String?,
        );
      });
    }
    servers.add(
      ServerObject(
        url: entry['url'] as String,
        description: entry['description'] as String?,
        variables: variables,
      ),
    );
  }
  return servers;
}

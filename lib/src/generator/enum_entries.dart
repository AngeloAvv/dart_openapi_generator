import '../model/schema_object.dart';
import '../name_registry/keyword_escaper.dart';

/// The constants of the Dart enum of [schema], in spec order.
///
/// Two wire values that sanitize to the same identifier (`in-progress`,
/// `in_progress`) keep the first one's and give the later ones a numeric
/// suffix.
List<({String wire, String dart})> enumEntries(EnumSchema schema) {
  final sanitized = [
    for (final value in schema.values)
      (wire: value.toString(), dart: _identifier(value.toString())),
  ];
  final taken = {for (final e in sanitized) e.dart};
  final claimed = <String>{};
  return [
    for (final e in sanitized)
      (
        wire: e.wire,
        dart: () {
          var dart = e.dart;
          if (!claimed.add(dart)) {
            var n = 1;
            do {
              n++;
              dart = '${e.dart}$n';
            } while (taken.contains(dart) || !claimed.add(dart));
          }
          return dart;
        }(),
      ),
  ];
}

String _identifier(String wire) {
  // Split on non-alphanumeric boundaries, then on camelCase boundaries.
  final words =
      wire
          .split(RegExp(r'[^a-zA-Z0-9]+'))
          .where((w) => w.isNotEmpty)
          .expand((w) => w.split(RegExp(r'(?<=[a-z])(?=[A-Z])')))
          .where((w) => w.isNotEmpty)
          .toList();
  var name =
      words.isEmpty
          ? 'enumEmpty'
          // camelCase the segments: first lowercase, rest capitalized.
          : words.first.toLowerCase() +
              words
                  .skip(1)
                  .map((w) => w[0].toUpperCase() + w.substring(1).toLowerCase())
                  .join();
  if (RegExp(r'^[0-9]').hasMatch(name)) name = 'enum$name';
  // Dart keywords and the members an enum already has.
  return escapeEnumValue(name);
}

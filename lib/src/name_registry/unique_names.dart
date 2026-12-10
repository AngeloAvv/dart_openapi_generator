/// [base] with the smallest numeric suffix (from 2) that is not in [taken];
/// the result is added to [taken].
String uniqueName(String base, Set<String> taken) {
  var candidate = base;
  var n = 1;
  while (!taken.add(candidate)) {
    n++;
    candidate = '$base$n';
  }
  return candidate;
}

/// Makes every name of [bases] unique and clear of [reserved]: the result is
/// aligned with [bases].
///
/// A base nobody else needs keeps its name; of several equal bases the first
/// one does, and the others get a numeric suffix (`name`, `name2`). A name
/// that is already taken by a suffix is never handed out twice, so the result
/// depends only on the order of [bases].
List<String> allocateUniqueNames(
  List<String> bases, {
  Set<String> reserved = const {},
}) {
  final taken = {...reserved};
  final result = List<String?>.filled(bases.length, null);
  // The first claim on a natural name is made before any suffix is picked.
  for (var i = 0; i < bases.length; i++) {
    if (taken.add(bases[i])) result[i] = bases[i];
  }
  for (var i = 0; i < bases.length; i++) {
    result[i] ??= uniqueName(bases[i], taken);
  }
  return [for (final name in result) name!];
}

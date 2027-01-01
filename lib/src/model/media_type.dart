/// How a generated method encodes a request body, or decodes a response body,
/// given its media type.
enum MediaTypeKind {
  /// `application/json`, with or without parameters (`; charset=utf-8`), and
  /// every `*/*+json` structured syntax (`application/problem+json`,
  /// `application/vnd.api+json`, ...).
  json,

  /// `application/x-www-form-urlencoded`.
  formUrlEncoded,

  /// `multipart/form-data`.
  multipart,

  /// `text/*` and the XML family: decoded as a `String`.
  text,

  /// Anything else (`application/octet-stream`, `image/png`, `*/*`, ...).
  other,
}

/// How the items of a streamed response body are told apart.
enum StreamFormat {
  /// `text/event-stream`: server-sent events.
  serverSentEvents,

  /// One item per line (`application/jsonl`, `application/x-ndjson`).
  lines,

  /// RFC 7464 JSON text sequences (`application/json-seq`).
  jsonSequence,
}

/// The format of the sequential media type [mediaType]; null when it is not
/// one.
StreamFormat? streamFormatOf(String mediaType) {
  final essence = mediaTypeEssence(mediaType);
  return switch (essence) {
    'text/event-stream' => StreamFormat.serverSentEvents,
    'application/jsonl' ||
    'application/x-ndjson' ||
    'application/ndjson' => StreamFormat.lines,
    'application/json-seq' => StreamFormat.jsonSequence,
    _ => essence.endsWith('+json-seq') ? StreamFormat.jsonSequence : null,
  };
}

/// Classifies [mediaType], a key of an OpenAPI `content` map.
///
/// Parameters (`; charset=utf-8`) and case are ignored.
MediaTypeKind classifyMediaType(String mediaType) {
  final essence = mediaTypeEssence(mediaType);
  if (essence == 'application/json' || essence.endsWith('+json')) {
    return MediaTypeKind.json;
  }
  if (essence == 'application/x-www-form-urlencoded') {
    return MediaTypeKind.formUrlEncoded;
  }
  if (essence == 'multipart/form-data') return MediaTypeKind.multipart;
  if (essence.startsWith('text/') ||
      essence == 'application/xml' ||
      essence.endsWith('+xml')) {
    return MediaTypeKind.text;
  }
  return MediaTypeKind.other;
}

/// Whether [mediaType] is a range that includes JSON: `*/*` or
/// `application/*`. With a schema that is not binary, its body is JSON.
bool isJsonRange(String mediaType) {
  final essence = mediaTypeEssence(mediaType);
  return essence == '*/*' || essence == 'application/*';
}

/// [mediaType] without its parameters, trimmed and lowercased:
/// `Application/JSON; charset=utf-8` → `application/json`.
String mediaTypeEssence(String mediaType) =>
    mediaType.split(';').first.trim().toLowerCase();

/// Picks, among the media types of a `content` map, the one a generated
/// method works with.
///
/// The first JSON media type wins, then `application/x-www-form-urlencoded`,
/// then `multipart/form-data`. When none of those is declared, the first
/// media type in spec order is returned: the generated method then exchanges
/// the body untyped. A range (`*/*`, `image/*`) is only picked when no
/// concrete media type is declared. Returns null for an empty map.
///
/// Request bodies and responses share the rule; a response never reaches the
/// form kinds in practice.
String? selectMediaType(Iterable<String> mediaTypes) {
  const preference = [
    MediaTypeKind.json,
    MediaTypeKind.formUrlEncoded,
    MediaTypeKind.multipart,
  ];
  for (final ranges in const [false, true]) {
    final candidates = mediaTypes.where(
      (m) => mediaTypeEssence(m).endsWith('/*') == ranges,
    );
    for (final kind in preference) {
      for (final mediaType in candidates) {
        if (classifyMediaType(mediaType) == kind) return mediaType;
      }
    }
    if (candidates.isNotEmpty) return candidates.first;
  }
  return null;
}

/// The method-name suffix of each media type of a request body, keyed by
/// media type, in the order of [mediaTypes]. [primary] (the media type that
/// keeps the plain method name) is left out.
///
/// `multipart/form-data` → `Multipart`, `application/x-www-form-urlencoded` →
/// `Form`, anything else is named after its subtype
/// (`application/octet-stream` → `OctetStream`, `application/vnd.api+json` →
/// `VndApiJson`, `image/*` → `Image`). A suffix shared by several media types
/// gets a number from the second one on.
Map<String, String> requestMediaTypeSuffixes(
  Iterable<String> mediaTypes,
  String? primary,
) {
  final taken = <String, int>{};
  final suffixes = <String, String>{};
  for (final mediaType in mediaTypes) {
    if (mediaType == primary) continue;
    final essence = mediaTypeEssence(mediaType);
    final String base;
    switch (classifyMediaType(mediaType)) {
      case MediaTypeKind.multipart:
        base = 'Multipart';
      case MediaTypeKind.formUrlEncoded:
        base = 'Form';
      default:
        final parts = essence.split('/');
        final subtype = parts.length > 1 ? parts[1] : parts[0];
        final words = RegExp(r'[a-z0-9]+')
            .allMatches(subtype.startsWith('*') ? parts[0] : subtype)
            .map((m) => m.group(0)!);
        final joined =
            words.map((w) => w[0].toUpperCase() + w.substring(1)).join();
        base = joined.isEmpty ? 'Any' : joined;
    }
    final count = taken.update(base, (n) => n + 1, ifAbsent: () => 1);
    suffixes[mediaType] = count == 1 ? base : '$base$count';
  }
  return suffixes;
}

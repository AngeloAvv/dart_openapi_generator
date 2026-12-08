import '../date_type.dart';
import '../model/schema_object.dart';

/// A `type: string` format that maps to a Dart type other than `String`.
enum WireFormat {
  /// `format: date-time` → `DateTime`, written per the `date_time_converter`.
  dateTime('DateTime'),

  /// `format: date` → `DateTime` at UTC midnight, written as `yyyy-MM-dd`.
  date('DateTime'),

  /// `format: uri` and `uri-reference` → `Uri`, written with `toString()`.
  uri('Uri');

  /// The Dart type of a value of this format.
  final String dartType;

  const WireFormat(this.dartType);

  /// The format of [schema], or null when it stays a plain `String` (or is not
  /// a string at all). `format: date` is only a [date] when [dateType] asks
  /// for a `DateTime`.
  static WireFormat? of(SchemaObject? schema, DateType dateType) =>
      schema is PrimitiveSchema
          ? fromFormat(schema.primitiveType, schema.format, dateType)
          : null;

  static WireFormat? fromFormat(
    String primitiveType,
    String? format,
    DateType dateType,
  ) {
    if (primitiveType != 'string') return null;
    return switch (format) {
      'date-time' => dateTime,
      'date' when dateType == DateType.dateTime => date,
      'uri' || 'uri-reference' => uri,
      _ => null,
    };
  }

  /// The expression decoding [json] (an expression of any type), for the
  /// formats that do not depend on the `date_time_converter`.
  String? decode(String json) => switch (this) {
    // The explicit time and `Z` pin the date to UTC midnight, not the local one.
    date => "DateTime.parse(($json as String) + 'T00:00:00Z')",
    uri => 'Uri.parse($json as String)',
    dateTime => null,
  };

  /// The expression encoding the non-null [value], for the formats that do not
  /// depend on the `date_time_converter`.
  String? encode(String value) => switch (this) {
    date => '$value.toIso8601String().substring(0, 10)',
    uri => '$value.toString()',
    dateTime => null,
  };
}

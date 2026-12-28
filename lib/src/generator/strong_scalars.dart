import '../date_type.dart';
import '../decimal_type.dart';
import '../uuid_type.dart';

/// The Dart types that stand for `format: uuid`, `decimal`, `date` and `uri`,
/// and how they are read from and written to JSON.
///
/// Every method takes the schema's `type` and `format` and answers null when
/// the schema is not one the configured options turn into a strong type, so a
/// caller falls through to its regular primitive handling.
///
/// Each strong type that gets used from a package is recorded in
/// [usedImports]; the generator of a file clears the set before it and reads
/// it after, to import exactly the packages that file needs. `DateTime` and
/// `Uri` come from `dart:core` and need no import.
final class StrongScalars {
  final UuidType uuidType;
  final DecimalType decimalType;
  final DateType dateType;

  /// Package imports of the strong types asked for since the last [reset].
  final Set<String> usedImports = {};

  StrongScalars({
    this.uuidType = UuidType.uuidValue,
    this.decimalType = DecimalType.decimal,
    this.dateType = DateType.dateTime,
  });

  static const uuidImport = 'package:uuid/uuid_value.dart';
  static const decimalImport = 'package:decimal/decimal.dart';

  void reset() => usedImports.clear();

  bool _isUuid(String type, String? format) =>
      uuidType == UuidType.uuidValue && type == 'string' && format == 'uuid';

  bool _isDecimal(String type, String? format) =>
      decimalType == DecimalType.decimal &&
      (type == 'string' || type == 'number') &&
      format == 'decimal';

  bool _isDate(String type, String? format) =>
      dateType == DateType.dateTime && type == 'string' && format == 'date';

  bool _isUri(String type, String? format) =>
      type == 'string' && (format == 'uri' || format == 'uri-reference');

  /// Whether [type]/[format] is mapped to a strong type.
  bool isStrong(String type, String? format) =>
      _isUuid(type, format) ||
      _isDecimal(type, format) ||
      _isDate(type, format) ||
      _isUri(type, format);

  /// The package import of the strong type of [type]/[format], without
  /// recording it; null for the types of `dart:core`.
  String? importOf(String type, String? format) =>
      _isUuid(type, format)
          ? uuidImport
          : _isDecimal(type, format)
          ? decimalImport
          : null;

  /// The package imports of the strong types named by the generated [source].
  /// The same word in a doc comment, a path or a key is not a type.
  List<String> importsIn(String source) {
    final code = source.replaceAll(RegExp(r'^\s*///.*$', multiLine: true), '');
    bool names(String type) =>
        RegExp('(?<![\\w\$/\'"-])$type(?![\\w\$/\'"-])').hasMatch(code);
    return [
      if (decimalType == DecimalType.decimal && names('Decimal')) decimalImport,
      if (uuidType == UuidType.uuidValue && names('UuidValue')) uuidImport,
    ];
  }

  /// `UuidValue`, `Decimal`, `DateTime` or `Uri`.
  String? dartType(String type, String? format) {
    if (!isStrong(type, format)) return null;
    final import = importOf(type, format);
    if (import != null) usedImports.add(import);
    return _isUuid(type, format)
        ? 'UuidValue'
        : _isDecimal(type, format)
        ? 'Decimal'
        : _isDate(type, format)
        ? 'DateTime'
        : 'Uri';
  }

  /// The expression decoding the JSON value [access].
  String? fromJson(String type, String? format, String access) {
    if (!isStrong(type, format)) return null;
    final import = importOf(type, format);
    if (import != null) usedImports.add(import);
    if (_isUuid(type, format)) return 'UuidValue.fromString($access as String)';
    // The explicit time and `Z` pin the date to UTC midnight, not the local
    // one.
    if (_isDate(type, format)) {
      return "DateTime.parse(($access as String) + 'T00:00:00Z')";
    }
    if (_isUri(type, format)) return 'Uri.parse($access as String)';
    // A `type: number` arrives as an int or a double; `toString()` keeps the
    // digits the server sent, where `toDouble()` would round them.
    return type == 'string'
        ? 'Decimal.parse($access as String)'
        : 'Decimal.parse($access.toString())';
  }

  /// The expression encoding the non-null value [access].
  String? toJson(String type, String? format, String access) {
    if (!isStrong(type, format)) return null;
    if (_isUuid(type, format)) return '$access.uuid';
    if (_isDate(type, format)) return _dateText(access);
    if (_isUri(type, format)) return '$access.toString()';
    return type == 'string' ? '$access.toString()' : '$access.toDouble()';
  }

  /// The expression writing the non-null value [access] as text (a path or
  /// query parameter, a form field).
  String? text(String type, String? format, String access) {
    if (!isStrong(type, format)) return null;
    return _isDate(type, format) ? _dateText(access) : '$access.toString()';
  }

  /// A `date` is written as `yyyy-MM-dd`.
  String _dateText(String access) =>
      '$access.toIso8601String().substring(0, 10)';
}

import '../decimal_type.dart';
import '../uuid_type.dart';

/// The Dart types that stand for `format: uuid` and `format: decimal`, and how
/// they are read from and written to JSON.
///
/// Every method takes the schema's `type` and `format` and answers null when
/// the schema is not one the configured options turn into a strong type, so a
/// caller falls through to its regular primitive handling.
///
/// Each strong type that gets used is recorded in [usedImports]; the generator
/// of a file clears the set before it and reads it after, to import exactly
/// the packages that file needs.
final class StrongScalars {
  final UuidType uuidType;
  final DecimalType decimalType;

  /// Package imports of the strong types asked for since the last [reset].
  final Set<String> usedImports = {};

  StrongScalars({
    this.uuidType = UuidType.uuidValue,
    this.decimalType = DecimalType.decimal,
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

  /// Whether [type]/[format] is mapped to a strong type.
  bool isStrong(String type, String? format) =>
      _isUuid(type, format) || _isDecimal(type, format);

  /// The package import of the strong type of [type]/[format], without
  /// recording it.
  String? importOf(String type, String? format) =>
      _isUuid(type, format)
          ? uuidImport
          : _isDecimal(type, format)
          ? decimalImport
          : null;

  /// `UuidValue` or `Decimal`.
  String? dartType(String type, String? format) {
    final import = importOf(type, format);
    if (import == null) return null;
    usedImports.add(import);
    return import == uuidImport ? 'UuidValue' : 'Decimal';
  }

  /// The expression decoding the JSON value [access].
  String? fromJson(String type, String? format, String access) {
    if (!isStrong(type, format)) return null;
    usedImports.add(importOf(type, format)!);
    if (_isUuid(type, format)) return 'UuidValue.fromString($access as String)';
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
    return type == 'string' ? '$access.toString()' : '$access.toDouble()';
  }

  /// The expression writing the non-null value [access] as text (a path or
  /// query parameter, a form field).
  String? text(String type, String? format, String access) =>
      isStrong(type, format) ? '$access.toString()' : null;
}

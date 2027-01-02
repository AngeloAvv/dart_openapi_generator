import 'package:code_builder/code_builder.dart';

import '../date_type.dart';
import '../decimal_type.dart';
import '../model/schema_object.dart';
import '../uuid_type.dart';

/// The Dart types that stand for `format: uuid`, `decimal`, `date`, `uri` and
/// base64 strings, and how they are read from and written to JSON.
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

  /// Whether [type]/[format] is read as a `Uri`, which the empty string is one
  /// of.
  bool isUri(String type, String? format) =>
      type == 'string' && (format == 'uri' || format == 'uri-reference');

  /// Whether [type]/[format] is a base64 string, read as a `Uint8List`.
  bool isBytes(String type, String? format) =>
      type == 'string' && (format == base64Format || format == base64UrlFormat);

  /// Whether [type]/[format] is mapped to a strong type.
  bool isStrong(String type, String? format) =>
      _isUuid(type, format) ||
      _isDecimal(type, format) ||
      _isDate(type, format) ||
      isUri(type, format) ||
      isBytes(type, format);

  /// The import of the strong type of [type]/[format], without recording it;
  /// null for the types of `dart:core`.
  String? importOf(String type, String? format) =>
      _isUuid(type, format)
          ? uuidImport
          : _isDecimal(type, format)
          ? decimalImport
          : isBytes(type, format)
          ? 'dart:typed_data'
          : null;

  /// The members of the generated extension on `Uint8List`, by name, and the
  /// `dart:convert` function each one calls.
  static const _encoders = {
    '_toBase64': 'base64Encode',
    '_toBase64Url': 'base64UrlEncode',
  };

  /// The file-level declarations the generated [source] calls.
  List<Code> helpersIn(String source) {
    final code = _codeOf(source);
    final encoders = [
      for (final MapEntry(:key, :value) in _encoders.entries)
        if (_names(code, key)) 'String $key() => $value(this);',
    ];
    return [
      if (encoders.isNotEmpty)
        Code('extension on Uint8List { ${encoders.join()} }'),
      if (_names(code, '_bytesFromJson'))
        const Code(
          '/// The bytes of a base64 string: either alphabet, padded or not, '
          'with or\n'
          '/// without line breaks.\n'
          'Uint8List _bytesFromJson(Object? value) => base64Decode('
          r"base64.normalize((value as String).replaceAll(RegExp(r'\s'), '')),"
          ');',
        ),
    ];
  }

  static bool _names(String code, String name) =>
      RegExp('(?<![\\w\$])$name(?![\\w\$])').hasMatch(code);

  /// The imports of the strong types named by the generated [source], and of
  /// what its [helpersIn] need. The same word in a comment or in the text of a
  /// string, such as a doc, a path or a key, is not a type.
  List<String> importsIn(String source) {
    final code = _codeOf(source);
    final hasHelpers = [
      ..._encoders.keys,
      '_bytesFromJson',
    ].any((name) => _names(code, name));
    return [
      if (hasHelpers) 'dart:convert',
      if (hasHelpers || _names(code, 'Uint8List')) 'dart:typed_data',
      if (decimalType == DecimalType.decimal && _names(code, 'Decimal'))
        decimalImport,
      if (uuidType == UuidType.uuidValue && _names(code, 'UuidValue'))
        uuidImport,
    ];
  }

  /// `UuidValue`, `Decimal`, `DateTime`, `Uri` or `Uint8List`.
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
        : isBytes(type, format)
        ? 'Uint8List'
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
    if (isUri(type, format)) return 'Uri.parse($access as String)';
    if (isBytes(type, format)) return '_bytesFromJson($access)';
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
    if (isUri(type, format)) return '$access.toString()';
    if (isBytes(type, format)) return _base64Text(format, access);
    return type == 'string' ? '$access.toString()' : '$access.toDouble()';
  }

  /// The expression writing the non-null value [access] as text (a path or
  /// query parameter, a form field).
  String? text(String type, String? format, String access) {
    if (!isStrong(type, format)) return null;
    if (isBytes(type, format)) return _base64Text(format, access);
    return _isDate(type, format) ? _dateText(access) : '$access.toString()';
  }

  /// An [access] ending in `?` stays null-aware.
  String _base64Text(String? format, String access) =>
      '$access.${format == base64UrlFormat ? '_toBase64Url' : '_toBase64'}()';

  /// A `date` is written as `yyyy-MM-dd`.
  String _dateText(String access) =>
      '$access.toIso8601String().substring(0, 10)';
}

final _identifierChar = RegExp(r'[\w$]');

/// The code of the Dart [source]: without its comments and the text of its
/// string literals, but with what their interpolations hold.
String _codeOf(String source) {
  final code = StringBuffer();
  var i = 0;
  bool at(String text) => source.startsWith(text, i);
  bool isIdentifierChar(int index) =>
      index >= 0 &&
      index < source.length &&
      _identifierChar.hasMatch(source[index]);

  // Block comments nest in Dart.
  void skipBlockComment() {
    var depth = 0;
    do {
      if (at('/*')) {
        depth++;
        i += 2;
      } else if (at('*/')) {
        depth--;
        i += 2;
      } else {
        i++;
      }
    } while (depth > 0 && i < source.length);
  }

  // Reads code to the end of [source] or, inside an interpolation, past the
  // brace closing it.
  void read({required bool interpolation}) {
    // Reads the string literal starting at its opening quote.
    void readString({required bool raw}) {
      final single = source[i];
      final quote = at(single * 3) ? single * 3 : single;
      i += quote.length;
      while (i < source.length && !at(quote)) {
        if (!raw && at(r'\')) {
          i += 2;
        } else if (!raw && at(r'${')) {
          i += 2;
          code.write(' ');
          read(interpolation: true);
          code.write(' ');
        } else if (!raw && at(r'$')) {
          // `$name`: the name holds no `$`.
          i++;
          code.write(' ');
          while (isIdentifierChar(i) && !at(r'$')) {
            code.write(source[i++]);
          }
          code.write(' ');
        } else {
          i++;
        }
      }
      i += quote.length;
    }

    var braces = 0;
    while (i < source.length) {
      final char = source[i];
      if (at('//')) {
        final end = source.indexOf('\n', i);
        i = end < 0 ? source.length : end;
      } else if (at('/*')) {
        skipBlockComment();
        code.write(' ');
      } else if (char == "'" || char == '"') {
        readString(raw: false);
        code.write(' ');
      } else if (char == 'r' &&
          !isIdentifierChar(i - 1) &&
          (source.startsWith("'", i + 1) || source.startsWith('"', i + 1))) {
        i++;
        readString(raw: true);
        code.write(' ');
      } else {
        if (char == '{') braces++;
        if (char == '}') {
          if (interpolation && braces == 0) {
            i++;
            return;
          }
          braces--;
        }
        code.write(char);
        i++;
      }
    }
  }

  read(interpolation: false);
  return code.toString();
}

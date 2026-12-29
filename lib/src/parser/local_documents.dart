import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../model/openapi_parse_exception.dart';
import 'source_map.dart';
import 'spec_sniffer.dart';

/// The files reached during one parse. A location is a file URI followed by
/// a decoded JSON Pointer. The entry document keeps its short "#" prefix.
final class LocalDocuments {
  final Uri _root;
  final Uint8List Function(String path) _read;
  final _files = <String, SniffResult>{};

  /// Only reached targets contribute to the strong scalar dependency check.
  /// Other definitions in a shared file may belong to a different API.
  final targets = Set<Map>.identity();

  LocalDocuments(String inputSpec, this._read)
    : _root = File(inputSpec).absolute.uri.normalizePath();

  SourceMap? sourceMapFor(String file) => _files[file]?.sourceMap;

  /// Resolve the file part only. Keep the fragment out of URI normalization:
  /// its percent escapes must be decoded exactly once, before pointer lookup.
  String resolveFile(String path, String caller) {
    final origin = caller.startsWith('file:') ? caller.split('#').first : '';
    if (path.isEmpty) return origin;
    final base = origin.isEmpty ? _root : Uri.parse(origin);
    final uri = Uri.parse(path);
    if (uri.authority.isNotEmpty ||
        uri.hasQuery ||
        (uri.hasScheme && !uri.isScheme('file')) ||
        path.contains(r'\')) {
      throw const FormatException('Expected a local file path.');
    }
    final file = base.resolveUri(uri);
    // Round-trip through a file path so equivalent encodings share a cache key.
    final normalized = File(file.toFilePath()).absolute.uri.normalizePath();
    return normalized == _root ? '' : normalized.toString();
  }

  Map<String, dynamic> load(String file) {
    final result = _files.putIfAbsent(file, () {
      final path = Uri.parse(file).toFilePath();
      try {
        final extension = p.extension(path).toLowerCase();
        return sniffSpec(
          _read(path),
          yaml: extension == '.yaml' || extension == '.yml',
        );
      } on OpenApiParseException catch (error) {
        throw FormatException('Cannot parse "$path". ${error.message}');
      } on FileSystemException catch (error) {
        throw FormatException('Cannot read "$path". ${error.message}');
      } on ArgumentError catch (error) {
        throw FormatException('Cannot read "$path". ${error.message}');
      }
    });
    return result.map;
  }
}

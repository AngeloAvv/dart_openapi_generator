import '../model/spec_document.dart';
import 'name_converter.dart';

/// Names of the members of the generated client class that are not services:
/// the auth helpers, which a service field must not take, and the
/// `dart:convert` values those helpers use unprefixed. The server members
/// (`servers` and `serverN`) are reserved per document.
const Set<String> kClientMemberNames = {
  'bearerAuth',
  'oauth2Auth',
  'basicAuth',
  'apiKeyAuth',
  'apiKeyQueryAuth',
  'base64',
  'utf8',
};

/// What the generated code calls the service of one tag.
typedef ServiceName = ({String className, String fileName, String fieldName});

/// The names of the services of a [SpecDocument]: the class and the file of
/// each, and the field of the client that holds it.
///
/// Two tags that convert to the same name (`pet.store` and `pet/store`, or
/// `$foo` and `foo`) must not share a class, a file or a field: the later one
/// gets a numeric suffix on all three. The service generator and the client
/// generator both read this single mapping, so they always agree.
final class ServiceNames {
  final Map<String, ServiceName> _byTag;

  ServiceNames._(this._byTag);

  /// The tag each generated service is named after: an operation's first tag,
  /// or `Default` when it has none.
  static Set<String> tagsOf(SpecDocument document) => {
    for (final op in document.operations)
      op.tags.isEmpty ? 'Default' : op.tags[0],
  };

  /// Allocates the names of the services of [document], in the alphabetical
  /// order of their tags.
  ///
  /// [clientClassName] is the (escaped) class name of the client that holds
  /// the services: no service may take it.
  factory ServiceNames.forDocument(
    SpecDocument document,
    String clientClassName,
  ) {
    final classes = <String>{clientClassName};
    final files = <String>{};
    final fields = <String>{
      ...kClientMemberNames,
      // A member may not be named like its class.
      clientClassName,
      'servers',
      for (var i = 0; i < document.servers.length; i++)
        if (document.servers[i].variables.isNotEmpty) 'server$i',
    };
    final byTag = <String, ServiceName>{};
    for (final tag in tagsOf(document).toList()..sort()) {
      final pascal = toClassIdentifier(tag);
      final snake = tagToSnake(tag);
      final member = toMemberIdentifier(tag);
      var n = 1;
      while (true) {
        final suffix = n == 1 ? '' : '$n';
        final className = '$pascal${suffix}Api';
        final fileName = 'services/$snake${suffix}_api.dart';
        if (!classes.contains(className) && !files.contains(fileName)) {
          // A field only a client member already has takes the next free
          // number on its own: the class and the file keep their names.
          var fieldName = '$member$suffix';
          for (var m = n < 2 ? 2 : n + 1; fields.contains(fieldName); m++) {
            fieldName = '$member$m';
          }
          classes.add(className);
          files.add(fileName);
          fields.add(fieldName);
          byTag[tag] = (
            className: className,
            fileName: fileName,
            fieldName: fieldName,
          );
          break;
        }
        n++;
      }
    }
    return ServiceNames._(byTag);
  }

  /// The names of the service of [tag].
  ServiceName of(String tag) =>
      _byTag[tag] ?? (throw StateError('No service for the tag "$tag".'));

  /// Every service class name.
  Set<String> get classNames => {for (final s in _byTag.values) s.className};
}

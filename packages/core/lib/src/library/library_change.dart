import 'package:jellyfin_api/jellyfin_api.dart';

/// What is known about a change on the server, so that only what shows it has to load again.
class LibraryChange {
  const LibraryChange.anything() : _marked = null, _libraries = null;

  /// Something was watched or marked, and nobody knows yet what that changed.
  const LibraryChange.watched() : _marked = null, _libraries = const {};

  /// These items were watched or marked.
  const LibraryChange.marked(Set<String> this._marked) : _libraries = const {};

  /// These libraries gained or lost something.
  const LibraryChange.content(Set<String> this._libraries) : _marked = const {};

  const LibraryChange._(this._marked, this._libraries);

  factory LibraryChange.fromMarks(Object? data) => switch (data) {
    {'UserDataList': final List<Object?> marks} => LibraryChange.marked({
      for (final mark in marks)
        if (mark case {'ItemId': final String id}) _normalize(id),
    }),
    _ => const LibraryChange.anything(),
  };

  /// Collections and playlists do not lie in a library, so without any named it could be all of them.
  factory LibraryChange.fromContent(Object? data) => switch (data) {
    {'CollectionFolders': final List<Object?> folders} when folders.isNotEmpty => LibraryChange.content({
      ...folders.whereType<String>().map(_normalize),
    }),
    _ => const LibraryChange._({}, null),
  };

  /// Null when it could be any.
  final Set<String>? _marked;
  final Set<String>? _libraries;

  static String _normalize(String id) => id.replaceAll('-', '');

  /// Whether nothing at all is known.
  bool get isAnything => _marked == null && _libraries == null;

  /// Whether all that is known is that something was watched here. See [LibraryChange.watched].
  bool get isWatched => _marked == null && !isContent;

  bool get isContent => _libraries == null || _libraries.isNotEmpty;

  bool isIn(BaseItemDto library) => _libraries?.contains(library.id) ?? true;

  bool isAbout(Iterable<BaseItemDto> items) => _marked == null || items.any((item) => _marked.contains(item.id));

  LibraryChange operator +(LibraryChange other) =>
      LibraryChange._(_join(_marked, other._marked), _join(_libraries, other._libraries));

  static Set<String>? _join(Set<String>? a, Set<String>? b) => a == null || b == null ? null : {...a, ...b};
}

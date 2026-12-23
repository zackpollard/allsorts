import 'package:jellyfin_api/jellyfin_api.dart';

/// What is known about a change on the server, so that only what shows it has to load again.
class LibraryChange {
  const LibraryChange.anything() : _marked = null, _libraries = null, _data = null;

  /// Something was watched or marked, and nobody knows yet what that changed.
  const LibraryChange.watched() : _marked = null, _libraries = const {}, _data = null;

  /// These were watched or marked, by id or by [UserItemDataDto.key]. With [data], the server has said how things stand
  /// with the only one there is.
  const LibraryChange.marked(Set<String> this._marked, {UserItemDataDto? data}) : _libraries = const {}, _data = data;

  /// These libraries gained or lost something.
  const LibraryChange.content(Set<String> this._libraries) : _marked = const {}, _data = null;

  const LibraryChange._(this._marked, this._libraries) : _data = null;

  factory LibraryChange.fromMarks(Object? data) => switch (data) {
    {'UserDataList': final List<Object?> marks} => LibraryChange.marked({
      for (final mark in marks)
        if (mark case {'ItemId': final String id}) ...[_normalize(id), if (mark case {'Key': final String key}) key],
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
  final UserItemDataDto? _data;

  /// Behind the key of a series come its season and episode, three digits each.
  static final _isPartOf = RegExp(r'^\d{3}(\d{3})?$');

  static String _normalize(String id) => id.replaceAll('-', '');

  /// Whether nothing at all is known.
  bool get isAnything => _marked == null && _libraries == null;

  bool get isContent => _libraries == null || _libraries.isNotEmpty;

  bool isIn(BaseItemDto library) => _libraries?.contains(library.id) ?? true;

  /// A series counts too when it is about one of its episodes, because it says how many are left.
  bool isAbout(Iterable<BaseItemDto> items) =>
      _marked == null || items.any((item) => _marked.contains(item.id) || _hasPart(item, _marked));

  /// [item] with what the server said about it, so that nobody has to load it again to see that. The same when it said
  /// nothing about this one.
  BaseItemDto applyTo(BaseItemDto item) => switch (_data) {
    final UserItemDataDto data when _marked!.contains(item.id) => BaseItemDto({...item.json, 'UserData': data.json}),
    _ => item,
  };

  static bool _hasPart(BaseItemDto item, Set<String> marked) {
    final key = item.userData?.key;
    return key != null &&
        const {BaseItemKind.series, BaseItemKind.season}.contains(item.type) &&
        marked.any((mark) => mark.startsWith(key) && _isPartOf.hasMatch(mark.substring(key.length)));
  }

  LibraryChange operator +(LibraryChange other) =>
      LibraryChange._(_join(_marked, other._marked), _join(_libraries, other._libraries));

  static Set<String>? _join(Set<String>? a, Set<String>? b) => a == null || b == null ? null : {...a, ...b};
}

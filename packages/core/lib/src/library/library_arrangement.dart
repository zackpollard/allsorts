import 'package:jellyfin_api/jellyfin_api.dart';

import '../accounts/profile.dart';
import '../observable.dart';

/// Folders of films, or of series, that can be shown as one library.
typedef LibraryFolder = ({String id, String name});

/// Which libraries someone sees, and in which order. The server keeps it, so it holds in every app.
class LibraryArrangement {
  LibraryArrangement({required JellyfinClient client, required Profile profile}) : _client = client, _profile = profile;

  static const _orderField = 'OrderedViews';
  static const _hiddenField = 'MyMediaExcludes';
  static const _leftOutField = 'LatestItemsExcludes';

  final JellyfinClient _client;
  final Profile _profile;

  /// All there are, hidden ones included, in their order.
  Future<List<BaseItemDto>> getLibraries() async => (await _client.userView.getUserViews(includeHidden: true)).items;

  Future<List<LibraryFolder>> getFolders() async => [
    for (final folder in await _client.userView.getGroupingOptions())
      if (folder.id case final String id) (id: id, name: folder.name ?? ''),
  ];

  void saveOrder(Iterable<BaseItemDto> libraries) =>
      _profile.configured<List<Object?>>(_orderField, initial: const []).value = [
        for (final library in libraries) library.id,
      ];

  Observable<bool> isHidden(BaseItemDto library) => _profile.listed(_hiddenField, library.id!);

  /// Left out of what is new and of what to continue with.
  Observable<bool> isLeftOut(BaseItemDto library) => _profile.listed(_leftOutField, library.id!);

  Observable<bool> isGrouped(LibraryFolder folder) => _profile.listed('GroupedFolders', folder.id);

  /// Calls back when one of [libraries] is hidden, left out, or the opposite. Returns the function that stops it.
  void Function() listen(Iterable<BaseItemDto> libraries, void Function() onChange) {
    final stops = [
      for (final library in libraries)
        for (final flag in [isHidden(library), isLeftOut(library)]) flag.listen((_) => onChange()),
    ];
    return () {
      for (final stop in stops) {
        stop();
      }
    };
  }
}

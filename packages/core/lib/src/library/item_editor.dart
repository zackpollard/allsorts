import 'package:jellyfin_api/jellyfin_api.dart';

import 'library.dart';

/// How thoroughly the server looks at an item again.
enum RefreshKind { newFiles, missing, replaceText, replaceAll }

/// Changes what the server keeps about an item. Each needs a right the menu checks first.
class ItemEditor {
  ItemEditor({required JellyfinClient client, required Library library}) : _client = client, _library = library;

  final JellyfinClient _client;
  final Library _library;

  /// Also deletes the files.
  Future<void> delete(String id) => _change(_client.library.deleteItem(itemId: id));

  /// The server answers at once and does the work later.
  Future<void> refresh(String id, RefreshKind kind) {
    final mode = kind == RefreshKind.newFiles ? MetadataRefreshMode.defaultValue : MetadataRefreshMode.fullRefresh;
    return _client.library.refreshItem(
      itemId: id,
      metadataRefreshMode: mode,
      imageRefreshMode: mode,
      replaceAllMetadata: kind == RefreshKind.replaceText || kind == RefreshKind.replaceAll,
      replaceAllImages: kind == RefreshKind.replaceAll,
    );
  }

  /// Takes something out of Continue watching without calling it watched.
  Future<void> forgetPosition(String id) => _change(
    _client.userData.updateItemUserData(itemId: id, body: UpdateUserItemDataDto.of(playbackPositionTicks: 0)),
  );

  /// Makes films of their own out of versions that were grouped by hand.
  Future<void> splitVersions(String id) => _change(_client.video.deleteAlternateSources(itemId: id));

  /// Also deletes the file they are in. The server only lets administrators.
  Future<void> deleteSubtitles(String versionId, int index) =>
      _change(_client.subtitle.deleteSubtitle(itemId: versionId, index: index));

  Future<void> _change(Future<void> request) async {
    await request;
    _library.markChanged();
  }
}

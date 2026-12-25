import 'dart:collection';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../observable.dart';
import '../portions.dart';
import 'collections.dart';
import 'item_abilities.dart';
import 'item_editor.dart';
import 'item_facts.dart';
import 'library.dart';
import 'library_change.dart';
import 'playlists.dart';

typedef Undo = Future<void> Function();

/// How far something has come that is done with one title after the other.
class BatchWork {
  /// How many titles are through with it.
  final done = Observable(0);

  bool get isStopped => _isStopped;
  bool _isStopped = false;

  /// What is on its way still arrives.
  void stop() => _isStopped = true;
}

/// What became of doing the same with several titles.
class BatchResult {
  const BatchResult({this.left = const [], this.failure, this.undo});

  /// Those that are as they were, because the server did not do it or somebody stopped before them.
  final List<BaseItemDto> left;

  /// Why, for the first of them that failed.
  final Exception? failure;

  /// Takes back what was done. Null where nothing was, or nobody can.
  final Undo? undo;
}

/// Does the same with several titles. The server has a request for one at a time, so each of them can fail by itself.
class BatchEditor {
  BatchEditor({
    required JellyfinClient client,
    required Library library,
    required ItemEditor editor,
    required Playlists playlists,
    required Collections collections,
  }) : _client = client,
       _library = library,
       _editor = editor,
       _playlists = playlists,
       _collections = collections;

  final JellyfinClient _client;
  final Library _library;
  final ItemEditor _editor;
  final Playlists _playlists;
  final Collections _collections;

  /// The same titles with what this person may do with each, which no list says. Those that are gone are left out.
  Future<List<BaseItemDto>> findRights(List<BaseItemDto> titles) async {
    final known = {
      // An address has room for so many.
      for (final ids in portionsOf([for (final title in titles) title.id!], idsPerRequest))
        for (final title in (await _client.library.getItems(
          ids: ids,
          fields: const [ItemFields.canDelete, ItemFields.canDownload],
          enableTotalRecordCount: false,
        )).items)
          title.id: title,
    };
    return [for (final title in titles) ?known[title.id]];
  }

  Future<BatchResult> setPlayed(List<BaseItemDto> titles, {required bool isPlayed, required BatchWork work}) {
    final before = <BaseItemDto>[];
    return _mark(
      titles,
      before: before,
      work: work,
      isDue: (title) => title.isPlayed != isPlayed,
      set: (title) async {
        // The server marks all that is in a series, and afterwards nobody could say what had been watched of it.
        final parts = title.isHolder ? await _listParts(title.id!) : [title];
        await _setPlayed(title.id!, isPlayed: isPlayed);
        before.addAll(parts.where((part) => part.isPlayed != isPlayed || part.isInProgress));
      },
      restore: _restoreWatched,
    );
  }

  Future<BatchResult> setFavorite(List<BaseItemDto> titles, {required bool isFavorite, required BatchWork work}) {
    final before = <BaseItemDto>[];
    return _mark(
      titles,
      before: before,
      work: work,
      isDue: (title) => title.isFavorite != isFavorite,
      set: (title) async {
        await _setFavorite(title.id!, isFavorite: isFavorite);
        before.add(title);
      },
      restore: (title) => _setFavorite(title.id!, isFavorite: !isFavorite),
    );
  }

  /// Also deletes the files.
  Future<BatchResult> delete(List<BaseItemDto> titles, {required BatchWork work}) async {
    final result = await _each(titles, (title) => _client.library.deleteItem(itemId: title.id!), work: work);
    _library.markChanged();
    return result;
  }

  Future<BatchResult> refresh(List<BaseItemDto> titles, RefreshKind kind, {required BatchWork work}) =>
      _each(titles, (title) => _editor.refresh(title.id!, kind), work: work);

  /// Makes these films or episodes versions of one.
  Future<void> joinVersions(List<BaseItemDto> titles) async {
    await _client.video.mergeVersions(ids: [for (final title in titles) title.id!]);
    _library.markChanged();
  }

  /// The server puts them at the end, and has the songs of an album there instead of the album.
  Future<BatchResult> addToPlaylist(String id, List<BaseItemDto> titles) async {
    final before = await _listEntries(id);
    await _playlists.add(id, [for (final title in titles) title.id!]);
    final added = (await _listEntries(id)).skip(before.length).toList();
    // An entry has the name of its title. With the same one in there twice, taking it out would take both.
    final isAlone = added.toSet().difference(before.toSet()).length == added.length;
    return BatchResult(undo: added.isNotEmpty && isAlone ? () => _playlists.removeAll(id, added) : null);
  }

  Future<BatchResult> addToCollection(String id, List<BaseItemDto> titles) async {
    final before = await _collections.listIds(id);
    final added = [
      for (final title in titles)
        if (!before.contains(title.id)) title.id!,
    ];
    await _collections.add(id, added);
    return BatchResult(undo: added.isEmpty ? null : () => _collections.remove(id, added));
  }

  Future<BatchResult> _mark(
    List<BaseItemDto> titles, {
    required List<BaseItemDto> before,
    required BatchWork work,
    required bool Function(BaseItemDto title) isDue,
    required Future<void> Function(BaseItemDto title) set,
    required Future<void> Function(BaseItemDto title) restore,
  }) async {
    final result = await _each(titles, (title) async => isDue(title) ? await set(title) : null, work: work);
    _tellMarked([...titles, ...before]);
    return BatchResult(
      left: result.left,
      failure: result.failure,
      undo: before.isEmpty
          ? null
          : () async {
              final result = await _each(before, restore, work: BatchWork());
              _tellMarked([...titles, ...before]);
              if (result.failure case final Exception failure) {
                throw failure;
              }
            },
    );
  }

  void _tellMarked(List<BaseItemDto> titles) => _library.markChanged(
    LibraryChange.marked({
      for (final title in titles) ...[title.id!, ?title.userData?.key],
    }),
  );

  /// A few at a time. When the server cannot be reached, the others do not wait for that one by one.
  static Future<BatchResult> _each(
    List<BaseItemDto> titles,
    Future<void> Function(BaseItemDto title) act, {
    required BatchWork work,
  }) async {
    final waiting = Queue.of(titles);
    final done = <BaseItemDto>{};
    Exception? failure;
    var isLost = false;

    Future<void> follow() async {
      while (waiting.isNotEmpty && !work.isStopped && !isLost) {
        final title = waiting.removeFirst();
        try {
          await act(title);
          done.add(title);
          work.done.value++;
        } on Exception catch (error) {
          failure ??= error;
          isLost = isLost || error is ServerUnreachable;
        }
      }
    }

    await Future.wait([for (var lane = 0; lane < batchLanes; lane++) follow()]);
    return BatchResult(left: [...titles.where((title) => !done.contains(title))], failure: failure);
  }

  Future<void> _setPlayed(String id, {required bool isPlayed}) =>
      isPlayed ? _client.userData.markPlayedItem(itemId: id) : _client.userData.markUnplayedItem(itemId: id);

  Future<void> _setFavorite(String id, {required bool isFavorite}) =>
      isFavorite ? _client.userData.markFavoriteItem(itemId: id) : _client.userData.unmarkFavoriteItem(itemId: id);

  Future<List<BaseItemDto>> _listParts(String id) async {
    final parts = await _client.library.getItems(
      parentId: id,
      recursive: true,
      isMissing: false,
      enableImages: false,
      enableTotalRecordCount: false,
    );
    return [...parts.items.where((part) => !part.isHolder)];
  }

  /// Only marking something as unwatched makes the server forget when it was watched.
  Future<void> _restoreWatched(BaseItemDto title) async {
    final before = title.userData!;
    if (!title.isPlayed) {
      await _setPlayed(title.id!, isPlayed: false);
    }
    if (title.isPlayed || title.isInProgress) {
      await _client.userData.updateItemUserData(
        itemId: title.id!,
        body: UpdateUserItemDataDto.of(
          played: title.isPlayed,
          playCount: before.playCount,
          playbackPositionTicks: before.playbackPositionTicks,
          lastPlayedDate: before.lastPlayedDate,
        ),
      );
    }
  }

  Future<List<String>> _listEntries(String id) async => (await _client.playlist.getPlaylist(playlistId: id)).itemIds;
}

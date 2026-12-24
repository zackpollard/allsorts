import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../library/item_facts.dart';
import 'download_wish.dart';
import 'person_downloads.dart';
import 'watch_note.dart';

/// What can be said about a question without the server. [isWhole] means as much as the server would say, and otherwise
/// only what is on this device.
typedef HereAnswer = ({Object? body, bool isWhole});

/// The questions that the pages and the player ask about titles that are here. Null for any other.
HereAnswer? answerFromHere(PersonDownloads here, String path, Map<String, Object?> query) {
  final uri = Uri.parse(path);
  HereAnswer? whole(Object? body) => body == null ? null : (body: body, isWhole: true);
  return switch (uri.pathSegments) {
    ['Items'] when query['ids'] is List => _listByIds(here, (query['ids']! as List).cast(), query),
    ['Items'] when query['parentId'] is String => _listIn(here, query['parentId']! as String, query),
    ['Items', final id] => whole(here.find(id)?.json),
    // What the server would show before a film is not worth waiting for when the film itself needs no server.
    ['Items', final id, 'Intros'] when here.findFile(id) != null => whole(_cut(const [], const {})),
    ['UserItems', final id, 'UserData'] when here.hasTitle(id) => whole(here.find(id)?.userData?.json),
    ['Playlists', final id, 'Items'] => _list(_findWish(here, DownloadKind.whole, id)?.titles, here, query),
    ['Videos', final id, 'AdditionalParts'] => _list(
      _findWish(here, DownloadKind.title, id)?.titles.skip(1),
      here,
      query,
    ),
    ['Shows', 'NextUp'] when query['seriesId'] is String => _findNext(here, query['seriesId']! as String),
    ['Shows', final id, 'Seasons'] => _listSeasons(here, id, query),
    ['Shows', final id, 'Episodes'] => _listEpisodes(here, id, query),
    _ => null,
  };
}

DownloadWish? _findWish(PersonDownloads here, DownloadKind kind, String id) =>
    here.wishes.where((wish) => wish.kind == kind && wish.item.id == id).firstOrNull;

/// The part of [items] that was asked for, without those that are not here. Null when nothing is.
HereAnswer? _list(Iterable<BaseItemDto>? items, PersonDownloads here, Map<String, Object?> query) {
  final present = [
    for (final item in items ?? const <BaseItemDto>[])
      if (here.findFile(item.id!) != null) ?here.find(item.id!)?.json,
  ];
  return present.isEmpty ? null : (body: _cut(present, query), isWhole: false);
}

Map<String, Object?> _cut(List<Map<String, Object?>> items, Map<String, Object?> query) {
  final start = min(query['startIndex'] as int? ?? 0, items.length);
  final limit = query['limit'] as int?;
  return {
    'Items': [...items.skip(start).take(limit ?? items.length)],
    'TotalRecordCount': items.length,
    'StartIndex': start,
  };
}

HereAnswer? _listByIds(PersonDownloads here, List<String> ids, Map<String, Object?> query) {
  final found = [for (final id in ids) ?here.find(id)?.json];
  return found.isEmpty ? null : (body: _cut(found, query), isWhole: found.length == ids.length);
}

/// What only says how the answer should look, or in which order, which is that of the album or season here.
const _ofForm = {
  'parentId',
  'recursive',
  'includeItemTypes',
  'mediaTypes',
  'sortBy',
  'sortOrder',
  'fields',
  'enableImages',
  'enableImageTypes',
  'imageTypeLimit',
  'enableUserData',
  'enableTotalRecordCount',
  'startIndex',
  'limit',
};

HereAnswer? _listIn(PersonDownloads here, String parentId, Map<String, Object?> query) {
  final isPlain = query.entries.every((entry) => entry.value == null || _ofForm.contains(entry.key));
  if (!isPlain) {
    return null;
  }

  final whole = _findWish(here, DownloadKind.whole, parentId);
  return _list(
    whole?.titles ?? here.titles.where((title) => title.albumId == parentId || title.seasonId == parentId),
    here,
    query,
  );
}

HereAnswer? _listSeasons(PersonDownloads here, String seriesId, Map<String, Object?> query) {
  final present = {for (final episode in _getEpisodes(here, seriesId)) episode.seasonId};
  final seasons = [...here.parents.where((parent) => present.contains(parent.id))]
    ..sort((a, b) => (a.indexNumber ?? 0).compareTo(b.indexNumber ?? 0));
  return seasons.isEmpty ? null : (body: _cut([for (final season in seasons) season.json], query), isWhole: false);
}

List<BaseItemDto> _getEpisodes(PersonDownloads here, String seriesId) =>
    [...here.titles.where((title) => title.seriesId == seriesId)]..sort(byNumber);

HereAnswer? _listEpisodes(PersonDownloads here, String seriesId, Map<String, Object?> query) {
  final all = _getEpisodes(here, seriesId);
  final (:season, :seasonId, :startItemId, :adjacentTo) = (
    season: query['season'],
    seasonId: query['seasonId'],
    startItemId: query['startItemId'],
    adjacentTo: query['adjacentTo'],
  );
  final wanted = [
    ...all.where(
      (episode) =>
          (season == null || episode.parentIndexNumber == season) && (seasonId == null || episode.seasonId == seasonId),
    ),
  ];
  final at = wanted.indexWhere((episode) => episode.id == (startItemId ?? adjacentTo));
  return _list(
    switch ((startItemId, adjacentTo)) {
      (null, null) => wanted,
      _ when at < 0 => null,
      (null, _) => wanted.sublist(max(0, at - 1), min(at + 2, wanted.length)),
      _ => wanted.skip(at),
    },
    here,
    query,
  );
}

/// The one after the last that was seen, or that was begun.
HereAnswer? _findNext(PersonDownloads here, String seriesId) {
  final episodes = _getEpisodes(here, seriesId);
  final begun = episodes.where((episode) => episode.resumePosition > Duration.zero).firstOrNull;
  final next = begun ?? episodes.skip(episodes.lastIndexWhere((episode) => episode.isPlayed) + 1).firstOrNull;
  return _list([?next], here, const {});
}

/// What the server is told about a title, as something to write down here.
typedef HereNote = ({
  String id,
  bool isMoving,
  WatchNote Function(WatchNote note, {required BaseItemDto item, required DateTime now, required bool isTold}) change,
});

/// Null for what says nothing about a title.
HereNote? readNote(String method, String path, Object? body) {
  final facts = body is Map<String, Object?> ? body : const <String, Object?>{};
  final playing = facts['ItemId'];
  final ticks = facts['PositionTicks'] as int?;
  final isOn = method == 'POST';
  return switch (Uri.parse(path).pathSegments) {
    ['Sessions', 'Playing'] when isOn && playing is String => (
      id: playing,
      isMoving: false,
      change: (note, {required item, required now, required isTold}) =>
          note.begin(item: item, now: now, isTold: isTold),
    ),
    ['Sessions', 'Playing', 'Progress'] when isOn && playing is String && ticks != null => (
      id: playing,
      isMoving: true,
      change: (note, {required item, required now, required isTold}) => note.moveTo(ticks, item: item, now: now),
    ),
    ['Sessions', 'Playing', 'Stopped'] when isOn && playing is String && facts['Failed'] != true => (
      id: playing,
      isMoving: false,
      change: (note, {required item, required now, required isTold}) =>
          note.moveTo(ticks ?? item.runTimeTicks ?? 0, item: item, now: now),
    ),
    ['UserPlayedItems', final id] => (
      id: id,
      isMoving: false,
      change: (note, {required item, required now, required isTold}) => note.mark(isPlayed: isOn, now: now),
    ),
    ['UserFavoriteItems', final id] => (
      id: id,
      isMoving: false,
      change: (note, {required item, required now, required isTold}) => note.like(isFavorite: isOn),
    ),
    ['UserItems', final id, 'UserData'] when isOn => (
      id: id,
      isMoving: false,
      change: (note, {required item, required now, required isTold}) =>
          note.save(UpdateUserItemDataDto(facts), now: now),
    ),
    _ => null,
  };
}

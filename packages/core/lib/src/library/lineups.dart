import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import 'item_abilities.dart';
import 'item_facts.dart';
import 'library.dart';

/// What to play one after another, and where to start.
class Lineup {
  const Lineup(this.items, {this.start = 0, this.from = Duration.zero});

  final List<BaseItemDto> items;
  final int start;

  /// Where in the first one to start.
  final Duration from;
}

/// Works out what plays when something is started that holds other things, such as a series or an artist.
class Lineups {
  Lineups({required JellyfinClient client, required Library library}) : _client = client, _library = library;

  static const _music = {BaseItemKind.musicArtist, BaseItemKind.musicAlbum, BaseItemKind.musicGenre};

  /// Not folders but names, which other items carry.
  static const _names = {
    BaseItemKind.musicArtist,
    BaseItemKind.musicGenre,
    BaseItemKind.genre,
    BaseItemKind.studio,
    BaseItemKind.person,
  };
  static const _albumOrder = [
    ItemSortBy.album,
    ItemSortBy.parentIndexNumber,
    ItemSortBy.indexNumber,
    ItemSortBy.sortName,
  ];

  final JellyfinClient _client;
  final Library _library;

  /// In its own order, carrying on from where it was left.
  Future<Lineup> of(BaseItemDto item) => switch (item.type) {
    BaseItemKind.series => _fromNextUp(item),
    BaseItemKind.season => _fromFirstUnwatched(item),
    BaseItemKind.boxSet => _inCollection(item),
    BaseItemKind.playlist => inPlaylist(item.id!),
    _ => _list(item),
  };

  Future<Lineup> shuffled(BaseItemDto item) => switch (item.type) {
    BaseItemKind.series => _episodes(item.id!, isRandom: true),
    BaseItemKind.season => _episodes(item.seriesId!, seasonId: item.id, isRandom: true),
    _ => _list(item, isRandom: true),
  };

  /// Starts at the entry with this [index], where it was left. Nothing when it is gone.
  Future<Lineup> inPlaylist(String id, {int index = 0}) async {
    final first = max(0, index - entriesBefore);
    final page = await _client.playlist.getPlaylistItems(playlistId: id, startIndex: first, limit: queueLimit);
    final chosen = page.items.elementAtOrNull(index - first);
    return chosen == null ? const Lineup([]) : Lineup(page.items, start: index - first, from: chosen.resumePosition);
  }

  Future<Lineup> _fromNextUp(BaseItemDto series) async {
    final next = await _library.getSeriesNextUp(series.id!);
    return Lineup(await _startingAt(next), from: next?.resumePosition ?? Duration.zero);
  }

  Future<List<BaseItemDto>> _startingAt(BaseItemDto? episode) async =>
      episode == null ? const [] : [episode, ...await _library.getFollowing(episode)];

  Future<Lineup> _fromFirstUnwatched(BaseItemDto season) async {
    final episodes = (await _episodes(season.seriesId!, seasonId: season.id)).items;
    final start = episodes.indexWhere((episode) => !episode.isPlayed);
    return start < 0 ? Lineup(episodes) : Lineup(episodes, start: start, from: episodes[start].resumePosition);
  }

  Future<Lineup> _episodes(String seriesId, {String? seasonId, bool isRandom = false}) async {
    final page = await _client.show.getEpisodes(
      seriesId: seriesId,
      seasonId: seasonId,
      isMissing: false,
      sortBy: isRandom ? ItemSortBy.random : null,
      limit: seasonId == null ? followingLimit : queueLimit,
    );
    return Lineup(page.items);
  }

  /// Asked for all at once, the server puts films by name and episodes first. So the order of the
  /// collection itself is kept by asking for what is directly in it, and then what is in that.
  Future<Lineup> _inCollection(BaseItemDto collection) async {
    final contents = await _client.library.getItems(parentId: collection.id, limit: queueLimit);
    final items = <BaseItemDto>[];
    for (final item in contents.items) {
      if (items.length >= queueLimit) {
        break;
      }

      if (item.type == BaseItemKind.series) {
        items.addAll(await _startingAt(await _library.getFirstEpisode(item.id!)));
      } else if (item.isHolder) {
        items.addAll((await _list(item)).items);
      } else if (item.canPlay) {
        items.add(item);
      }
    }
    return Lineup([...items.take(queueLimit)]);
  }

  Future<Lineup> _list(BaseItemDto item, {bool isRandom = false}) async {
    List<String>? idFor(Set<BaseItemKind> kinds) => kinds.contains(item.type) ? [item.id!] : null;
    final isMusic = _music.contains(item.type) || item.collectionType == CollectionType.music;
    // The names of episodes start with their number, so without this the first of every series would come first.
    final order = isMusic ? _albumOrder : [ItemSortBy.seriesSortName, ItemSortBy.sortName];
    final page = await _client.library.getItems(
      parentId: _names.contains(item.type) ? null : item.id,
      artistIds: idFor(const {BaseItemKind.musicArtist}),
      genreIds: idFor(const {BaseItemKind.genre, BaseItemKind.musicGenre}),
      studioIds: idFor(const {BaseItemKind.studio}),
      personIds: idFor(const {BaseItemKind.person}),
      recursive: true,
      filters: [ItemFilter.isNotFolder],
      mediaTypes: [if (!isMusic) MediaType.video, if (isMusic || !_names.contains(item.type)) MediaType.audio],
      isMissing: false,
      collapseBoxSetItems: false,
      sortBy: isRandom ? [ItemSortBy.random] : order,
      limit: queueLimit,
    );
    return Lineup(isRandom ? page.items : _putSpecialsLast(page.items));
  }

  /// By name, the specials of a series come before its first season.
  static List<BaseItemDto> _putSpecialsLast(List<BaseItemDto> items) {
    final ordered = <BaseItemDto>[];
    final specials = <BaseItemDto>[];
    for (final item in items) {
      if (specials.isNotEmpty && item.seriesId != specials.first.seriesId) {
        ordered.addAll(specials);
        specials.clear();
      }
      final isSpecial = item.type == BaseItemKind.episode && item.parentIndexNumber == specialsSeason;
      (isSpecial ? specials : ordered).add(item);
    }
    return [...ordered, ...specials];
  }
}

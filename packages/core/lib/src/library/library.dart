import 'package:jellyfin_api/jellyfin_api.dart';

import '../books/reading_facts.dart';
import '../constants.dart';
import '../observable.dart';
import '../ports.dart';
import 'browse.dart';
import 'filter_options.dart';
import 'item_filters.dart';
import 'item_query.dart';
import 'item_source.dart';
import 'library_change.dart';
import 'paged_list.dart';

class Library {
  Library({required JellyfinClient client, required Logger logger})
    : _client = client,
      _logger = logger,
      _source = ItemSource(client),
      browse = Browse(client: client, logger: logger);

  /// Libraries this version can show.
  static const _collections = {
    CollectionType.movies,
    CollectionType.tvshows,
    CollectionType.boxsets,
    CollectionType.homevideos,
    CollectionType.books,
    CollectionType.musicvideos,
    CollectionType.playlists,
    CollectionType.music,
    CollectionType.folders,
    CollectionType.livetv,
    CollectionType.unknown,
    null,
  };

  final JellyfinClient _client;
  final Logger _logger;
  final ItemSource _source;
  final Browse browse;
  String? _lastSurprise;

  /// Changes whenever something was watched or marked, so lists know to reload.
  final revision = Observable(0);

  /// What the last change of [revision] was about.
  LibraryChange get change => _change;
  LibraryChange _change = const LibraryChange.anything();

  void markChanged([LibraryChange change = const LibraryChange.anything()]) {
    _change = change;
    revision.value++;
  }

  Future<List<BaseItemDto>> getViews() async {
    final views = await _client.userView.getUserViews();
    return [...views.items.where((view) => _collections.contains(view.collectionType))];
  }

  /// How much there is in a library of what people look for there. Null where a number says nothing.
  Future<int?> count(BaseItemDto view) async {
    final kinds = switch (view.collectionType) {
      CollectionType.music => const [BaseItemKind.musicAlbum],
      CollectionType.homevideos => const [BaseItemKind.photo, BaseItemKind.video],
      _ => ItemQuery.inside(view).kinds,
    };
    return kinds.isEmpty ? null : await _source.count(ItemQuery(parentId: view.id, kinds: kinds));
  }

  PagedList<BaseItemDto> list(ItemQuery query) => PagedList(pageSize: pageSize, load: _source.pages(query));

  /// The whole list, or the start of it when it is too long to play.
  Future<List<BaseItemDto>> getPlayable(ItemQuery query) => _source.getFirst(query, limit: queueLimit);

  /// One of these at random, but not the same one twice in a row. What this person has seen only comes once nothing else
  /// is left. Null when there is no other.
  Future<BaseItemDto?> getSurprise(ItemQuery query) async {
    final states = switch (query.choices) {
      final choices when choices.has(FilterChoice.played) => const [ItemFilter.isPlayed],
      final choices when choices.has(FilterChoice.unplayed) => const [ItemFilter.isUnplayed],
      _ => const [ItemFilter.isUnplayed, ItemFilter.isPlayed],
    };
    for (final state in states) {
      final picks = await _source.getFirst(
        query.copyWith(sort: ItemSort.random, filters: {...query.filters, state}),
        limit: 2,
      );
      if (picks.where((title) => title.id != _lastSurprise).firstOrNull case final BaseItemDto title) {
        _lastSurprise = title.id;
        return title;
      }
    }
    return null;
  }

  /// Where the names with a letter start in a list that is [ItemQuery.isInNameOrder].
  Future<int> findLetter(ItemQuery query, String letter) => _source.findLetter(query, letter);

  FilterOptions filterOptions(ItemQuery query) => FilterOptions(client: _client, query: query);

  /// [known] is how many there are now.
  ChoiceCount choiceCount(ItemQuery query, {int? known}) => ChoiceCount(
    known: known,
    logger: _logger,
    count: (choices) => _source.count(query.copyWith(choices: choices)),
  );

  /// Everything about one item, including its media versions.
  Future<BaseItemDto> getItem(String id) => _client.library.getItem(itemId: id);

  /// Any video with its files, for what is the same for all of them. Null where this person sees none.
  Future<BaseItemDto?> findVideo() async {
    const query = ItemQuery(
      kinds: [BaseItemKind.movie, BaseItemKind.episode, BaseItemKind.video, BaseItemKind.musicVideo],
    );
    final some = await _source.getFirst(query, limit: 1);
    return some.isEmpty ? null : await getItem(some.single.id!);
  }

  /// In the order asked for, without those this person cannot see.
  Future<List<BaseItemDto>> getItems(List<String> ids) => _source.getInOrder(ids);

  Future<List<BaseItemDto>> getSeasons(String seriesId) async =>
      (await _client.show.getSeasons(seriesId: seriesId, enableImageTypes: cardImages)).items;

  Future<List<BaseItemDto>> getEpisodes({required String seriesId, required String seasonId}) async =>
      (await _client.show.getEpisodes(
        seriesId: seriesId,
        seasonId: seasonId,
        fields: [ItemFields.overview],
        enableImageTypes: cardImages,
      )).items;

  Future<List<BaseItemDto>> getSimilar(String id) async =>
      (await _client.library.getSimilarItems(itemId: id, limit: shelfLimit, fields: cardFields)).items;

  /// The episode to offer on a series page: the one in progress, else the next, else the first.
  Future<BaseItemDto?> getSeriesNextUp(String seriesId) async {
    final next = await _client.show.getNextUp(seriesId: seriesId, limit: 1, enableResumable: true);
    return next.items.firstOrNull ?? await getFirstEpisode(seriesId);
  }

  /// Where a series starts, which is at a special only when it has nothing else.
  Future<BaseItemDto?> getFirstEpisode(String seriesId) async {
    // Asked for everything, the server puts the specials first, however many there are.
    BaseItemDto? special;
    for (final season in const [1, null]) {
      final page = await _client.show.getEpisodes(
        seriesId: seriesId,
        season: season,
        isMissing: false,
        limit: followingLimit,
      );
      if (page.items.where((episode) => episode.parentIndexNumber != specialsSeason).firstOrNull
          case final BaseItemDto episode) {
        return episode;
      }

      special = page.items.firstOrNull;
    }
    return special;
  }

  /// All comics of a series, or all files of an audiobook, in order. Just [item] when it stands alone.
  Future<List<BaseItemDto>> getVolumes(BaseItemDto item) async {
    if (item.wholeName == null) {
      return [item];
    }

    // Cards do not know which folder they are in.
    final folderId = item.parentId ?? (await getItem(item.id!)).parentId;
    final volumes = <BaseItemDto>[];
    for (var start = 0; ; start += queueLimit) {
      final neighbours = (await _client.library.getItems(
        parentId: folderId,
        includeItemTypes: [item.type!],
        sortBy: [
          item.type == BaseItemKind.book ? ItemSortBy.seriesSortName : ItemSortBy.album,
          ItemSortBy.parentIndexNumber,
          ItemSortBy.indexNumber,
          ItemSortBy.sortName,
        ],
        fields: cardFields,
        enableImageTypes: cardImages,
        imageTypeLimit: 1,
        startIndex: start,
        limit: queueLimit,
      )).items;
      volumes.addAll(neighbours.where((other) => other.wholeName == item.wholeName));
      // In a folder of thousands the others need not be looked through, because what belongs together is in one place.
      final hasAll = volumes.isNotEmpty && neighbours.lastOrNull?.wholeName != item.wholeName;
      if (hasAll || neighbours.length < queueLimit) {
        return volumes.any((volume) => volume.id == item.id) ? volumes : [item];
      }
    }
  }

  /// What plays after an item that was started by itself: for an episode or a file of an audiobook, the later ones.
  Future<List<BaseItemDto>> getFollowing(BaseItemDto item, {int limit = followingLimit}) async {
    if (item.type == BaseItemKind.audioBook) {
      final files = await getVolumes(item);
      return files.sublist(files.indexWhere((file) => file.id == item.id) + 1);
    }

    if (item.type != BaseItemKind.episode || item.seriesId == null) {
      return const [];
    }

    final episodes = await _client.show.getEpisodes(
      seriesId: item.seriesId!,
      startItemId: item.id,
      isMissing: false,
      // The first one is the item itself.
      limit: limit + 1,
    );
    return [...episodes.items.where((episode) => episode.id != item.id)];
  }

  Future<UserItemDataDto> setPlayed(String id, {required bool isPlayed}) =>
      _mark(id, isPlayed ? _client.userData.markPlayedItem(itemId: id) : _client.userData.markUnplayedItem(itemId: id));

  Future<UserItemDataDto> setFavorite(String id, {required bool isFavorite}) => _mark(
    id,
    isFavorite ? _client.userData.markFavoriteItem(itemId: id) : _client.userData.unmarkFavoriteItem(itemId: id),
  );

  Future<UserItemDataDto> _mark(String id, Future<UserItemDataDto> request) async {
    final data = await request;
    markChanged(LibraryChange.marked({id, ?data.key}, data: data));
    return data;
  }
}

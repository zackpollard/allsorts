import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../observable.dart';
import '../ports.dart';
import 'item_query.dart';
import 'paged_list.dart';

enum ShelfKind { continueWatching, nextUp, latest }

class Shelf {
  const Shelf({required this.kind, required this.items, this.view});

  final ShelfKind kind;
  final List<BaseItemDto> items;

  /// The library a `latest` shelf belongs to.
  final BaseItemDto? view;
}

class Library {
  Library({required JellyfinClient client, required Logger logger}) : _client = client, _logger = logger;

  static const _images = [ImageType.primary, ImageType.backdrop, ImageType.thumb, ImageType.logo];
  static const _notALetter = '#';
  static const _titleKinds = [BaseItemKind.movie, BaseItemKind.series, BaseItemKind.boxSet];

  /// Libraries this version can show. Music, books and photos follow later.
  static const _collections = {
    CollectionType.movies,
    CollectionType.tvshows,
    CollectionType.boxsets,
    CollectionType.homevideos,
    CollectionType.musicvideos,
    CollectionType.folders,
    CollectionType.livetv,
    CollectionType.unknown,
    null,
  };

  final JellyfinClient _client;
  final Logger _logger;

  /// Changes whenever something was watched or marked, so lists know to reload.
  final revision = Observable(0);

  void markChanged() => revision.value++;

  Future<List<BaseItemDto>> getViews() async {
    final views = await _client.userView.getUserViews();
    return [...views.items.where((view) => _collections.contains(view.collectionType))];
  }

  /// Leaves out shelves that are empty or fail. Fails only when every shelf does.
  Future<List<Shelf>> getHome(List<BaseItemDto> views) async {
    final requests = [
      (kind: ShelfKind.continueWatching, view: null, load: _getResume),
      (kind: ShelfKind.nextUp, view: null, load: _getNextUp),
      for (final view in views)
        // What is new on television is only new to the guide.
        if (view.collectionType != CollectionType.livetv)
          (kind: ShelfKind.latest, view: view, load: () => _getLatest(view)),
    ];
    Object? failure;
    final shelves = await Future.wait([
      for (final request in requests)
        request
            .load()
            .then<Shelf?>((items) => Shelf(kind: request.kind, view: request.view, items: items))
            .onError<Exception>((error, stack) {
              _logger.error('Shelf ${request.kind.name} failed', error, stack);
              failure = error;
              return null;
            }),
    ]);
    final loaded = shelves.nonNulls.toList();
    if (loaded.isEmpty && failure != null) {
      throw failure!;
    }

    return [...loaded.where((shelf) => shelf.items.isNotEmpty)];
  }

  PagedList<BaseItemDto> list(ItemQuery query) => PagedList(
    pageSize: pageSize,
    load: (start, limit) async {
      final page = await _client.library.getItems(
        parentId: query.parentId,
        recursive: query.isRecursive,
        includeItemTypes: _unlessEmpty(query.kinds),
        // Folders come before what lies beside them.
        sortBy: [if (!query.isRecursive) ItemSortBy.isFolder, ...query.sort.fields],
        sortOrder: [if (!query.isRecursive) SortOrder.ascending, query.order ?? query.sort.order],
        filters: _unlessEmpty(query.filters),
        nameStartsWith: query.startsWith == _notALetter ? null : query.startsWith,
        nameLessThan: query.startsWith == _notALetter ? 'A' : null,
        genreIds: _unlessEmpty(query.genreIds),
        studioIds: _unlessEmpty(query.studioIds),
        personIds: _unlessEmpty(query.personIds),
        artistIds: _unlessEmpty(query.artistIds),
        albumArtistIds: _unlessEmpty(query.albumArtistIds),
        enableImageTypes: _images,
        imageTypeLimit: 1,
        startIndex: start,
        limit: limit,
      );
      return (items: page.items, total: page.totalRecordCount ?? page.items.length);
    },
  );

  /// Everything about one item, including its media versions.
  Future<BaseItemDto> getItem(String id) => _client.library.getItem(itemId: id);

  Future<List<BaseItemDto>> getSeasons(String seriesId) async =>
      (await _client.show.getSeasons(seriesId: seriesId, enableImageTypes: _images)).items;

  Future<List<BaseItemDto>> getEpisodes({required String seriesId, required String seasonId}) async =>
      (await _client.show.getEpisodes(
        seriesId: seriesId,
        seasonId: seasonId,
        fields: [ItemFields.overview],
        enableImageTypes: _images,
      )).items;

  Future<List<BaseItemDto>> getSimilar(String id) async =>
      (await _client.library.getSimilarItems(itemId: id, limit: shelfLimit)).items;

  /// The episode to offer on a series page: the one in progress, else the next, else the first.
  Future<BaseItemDto?> getSeriesNextUp(String seriesId) async {
    final next = await _client.show.getNextUp(seriesId: seriesId, limit: 1, enableResumable: true);
    if (next.items.isNotEmpty) {
      return next.items.first;
    }

    return (await _client.show.getEpisodes(seriesId: seriesId, limit: 1)).items.firstOrNull;
  }

  /// What plays after an item that was started by itself: for an episode, the later ones.
  Future<List<BaseItemDto>> getFollowing(BaseItemDto item) async {
    if (item.type != BaseItemKind.episode || item.seriesId == null) {
      return const [];
    }

    final episodes = await _client.show.getEpisodes(
      seriesId: item.seriesId!,
      startItemId: item.id,
      isMissing: false,
      limit: followingLimit,
    );
    return [...episodes.items.where((episode) => episode.id != item.id)];
  }

  /// Episodes come last. There are so many that they would bury the film being looked for.
  Future<List<BaseItemDto>> search(String term) async {
    if (term.trim().isEmpty) {
      return const [];
    }

    final found = await Future.wait([
      for (final kinds in const [
        _titleKinds,
        [BaseItemKind.episode],
      ])
        _client.library.getItems(
          searchTerm: term.trim(),
          recursive: true,
          includeItemTypes: kinds,
          enableImageTypes: _images,
          imageTypeLimit: 1,
          limit: searchLimit,
        ),
    ]);
    return [for (final result in found) ...result.items];
  }

  Future<UserItemDataDto> setPlayed(String id, {required bool isPlayed}) =>
      _mark(isPlayed ? _client.userData.markPlayedItem(itemId: id) : _client.userData.markUnplayedItem(itemId: id));

  Future<UserItemDataDto> setFavorite(String id, {required bool isFavorite}) => _mark(
    isFavorite ? _client.userData.markFavoriteItem(itemId: id) : _client.userData.unmarkFavoriteItem(itemId: id),
  );

  Future<UserItemDataDto> _mark(Future<UserItemDataDto> request) async {
    final data = await request;
    markChanged();
    return data;
  }

  Future<List<BaseItemDto>> _getResume() async => (await _client.library.getResumeItems(
    mediaTypes: [MediaType.video],
    limit: shelfLimit,
    enableImageTypes: _images,
    imageTypeLimit: 1,
  )).items;

  Future<List<BaseItemDto>> _getNextUp() async => (await _client.show.getNextUp(
    limit: shelfLimit,
    enableResumable: false,
    enableImageTypes: _images,
    imageTypeLimit: 1,
  )).items;

  Future<List<BaseItemDto>> _getLatest(BaseItemDto view) => _client.library.getLatestMedia(
    parentId: view.id,
    limit: shelfLimit,
    enableImageTypes: _images,
    imageTypeLimit: 1,
  );

  List<T>? _unlessEmpty<T>(Iterable<T> values) => values.isEmpty ? null : [...values];
}

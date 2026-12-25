import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/filter_options.dart';
import '../library/item_filters.dart';
import '../library/item_query.dart';
import '../library/library.dart';
import '../library/name_range.dart';
import '../library/paged_list.dart';
import '../ports.dart';
import '../preferences.dart';
import 'lyrics.dart';
import 'music_facts.dart';
import 'music_query.dart';

enum MusicShelfKind { latest, recent, frequent, favoriteArtists, favoriteAlbums, favoriteSongs }

class MusicShelf {
  const MusicShelf({required this.kind, required this.items});

  final MusicShelfKind kind;
  final List<BaseItemDto> items;
}

/// An album with what belongs around it.
class AlbumPage {
  const AlbumPage({
    required this.album,
    required this.tracks,
    required this.moreFromArtist,
    required this.similar,
    required this.videos,
  });

  final BaseItemDto album;
  final List<BaseItemDto> tracks;
  final List<BaseItemDto> moreFromArtist;
  final List<BaseItemDto> similar;
  final List<BaseItemDto> videos;
}

class ArtistPage {
  const ArtistPage({
    required this.artist,
    required this.songs,
    required this.albums,
    required this.appearsOn,
    required this.videos,
    required this.similar,
  });

  final BaseItemDto artist;

  /// Enough to go on with, the ones this person plays most first.
  final List<BaseItemDto> songs;
  final List<BaseItemDto> albums;
  final List<BaseItemDto> appearsOn;
  final List<BaseItemDto> videos;
  final List<BaseItemDto> similar;
}

/// Finds music on the server.
class Music {
  Music({
    required JellyfinClient client,
    required Library library,
    required Logger logger,
    required KeyValueStore store,
    required String accountId,
  }) : _client = client,
       _library = library,
       _logger = logger,
       _store = store,
       _accountId = accountId;

  static const _images = [ImageType.primary];
  static const _newestFirst = [ItemSortBy.premiereDate, ItemSortBy.productionYear, ItemSortBy.sortName];
  static const _asOnAlbum = [ItemSortBy.parentIndexNumber, ItemSortBy.indexNumber, ItemSortBy.sortName];
  static const _byAlbum = [ItemSortBy.album, ..._asOnAlbum];

  final JellyfinClient _client;
  final Library _library;
  final Logger _logger;
  final KeyValueStore _store;
  final String _accountId;

  /// The order someone chose for one kind of list in one library.
  Setting<MusicSort> sortOf(String? viewId, MusicKind kind) =>
      Setting.choice(_store, '$_accountId/sort/$viewId/${kind.name}', kind.sorts, initial: kind.sorts.first);

  Setting<bool> isReversed(String? viewId, MusicKind kind) =>
      Setting.flag(_store, '$_accountId/reversed/$viewId/${kind.name}', initial: false);

  /// The server mixes again for every page, so a random list is one page and no more.
  PagedList<BaseItemDto> list(MusicQuery query) {
    final isRandom = query.sort == MusicSort.random;
    return PagedList(
      pageSize: isRandom ? queueLimit : pageSize,
      load: (start, limit) async {
        final page = await _getPage(query, start: start, limit: limit);
        final isWhole = isRandom || query.kind == MusicKind.genres;
        // The server leaves out the total of short lists of genres.
        final total = page.totalRecordCount ?? 0;
        return (items: page.items, total: isWhole || total < page.items.length ? page.items.length : total);
      },
    );
  }

  /// Where the names with a letter start in a list that is [MusicQuery.isInNameOrder].
  Future<int> findLetter(MusicQuery query, String letter) => placeOfLetter(
    letter,
    isAscending: query.order == SortOrder.ascending,
    count: (names) => _count(query, names: names),
  );

  /// [known] is how many there are now.
  ChoiceCount choiceCount(MusicQuery query, {int? known}) => ChoiceCount(
    known: known,
    logger: _logger,
    count: (choices) => _count(query.copyWith(choices: choices)),
  );

  Future<int> _count(MusicQuery query, {NameRange? names}) async =>
      (await _getPage(query, start: 0, limit: 1, names: names)).totalRecordCount ?? 0;

  Future<BaseItemDtoQueryResult> _getPage(
    MusicQuery query, {
    required int start,
    required int limit,
    NameRange? names,
  }) {
    final choices = query.choices;
    final filters = choices.has(FilterChoice.liked) ? [ItemFilter.isFavorite] : null;
    final genres = _unlessEmpty(choices[FilterGroup.genres]);
    final years = _unlessEmpty(choices[FilterGroup.years].map(int.parse));
    final ratings = _unlessEmpty(choices[FilterGroup.ratings]);
    final tags = _unlessEmpty(choices[FilterGroup.tags]);
    final (:first, :before) = names ?? namesWith(query.startsWith);
    switch (query.kind) {
      case MusicKind.artists || MusicKind.albumArtists:
        final get = query.kind == MusicKind.artists ? _client.artist.getArtists : _client.artist.getAlbumArtists;
        return get(
          parentId: query.parentId,
          filters: filters,
          genres: genres,
          years: years,
          officialRatings: ratings,
          tags: tags,
          nameStartsWith: first,
          nameLessThan: before,
          sortBy: query.sort.fields,
          sortOrder: [query.order],
          enableImageTypes: _images,
          imageTypeLimit: 1,
          startIndex: start,
          limit: limit,
        );
      case MusicKind.genres:
        return _client.genre.getGenres(
          parentId: query.parentId,
          sortBy: query.sort.fields,
          enableImageTypes: _images,
          imageTypeLimit: 1,
        );
      case MusicKind.albums || MusicKind.songs || MusicKind.playlists:
        return _client.library.getItems(
          parentId: query.parentId,
          recursive: true,
          includeItemTypes: [query.kind.item],
          // Those of films are kept in the same place.
          mediaTypes: query.kind == MusicKind.playlists ? const [MediaType.audio] : null,
          artistIds: query.artistId == null ? null : [query.artistId!],
          genreIds: query.genreId == null ? null : [query.genreId!],
          filters: filters,
          genres: genres,
          years: years,
          officialRatings: ratings,
          tags: tags,
          nameStartsWith: first,
          nameLessThan: before,
          sortBy: query.sort.fields,
          sortOrder: [query.order],
          enableImageTypes: _images,
          imageTypeLimit: 1,
          startIndex: start,
          limit: limit,
        );
    }
  }

  /// What there is to choose from when narrowing a list down.
  FilterOptions filterOptions(MusicQuery query) => FilterOptions(
    client: _client,
    query: ItemQuery(parentId: query.parentId, kinds: [query.kind.item]),
  );

  /// Leaves out shelves that are empty or fail. Fails only when every shelf does.
  Future<List<MusicShelf>> getSuggestions(String viewId) async {
    final requests = {
      MusicShelfKind.latest: _client.library.getLatestMedia(
        parentId: viewId,
        includeItemTypes: [BaseItemKind.audio],
        limit: shelfLimit,
        enableImageTypes: _images,
        imageTypeLimit: 1,
      ),
      MusicShelfKind.recent: _getSongsBy(ItemSortBy.datePlayed, viewId),
      MusicShelfKind.frequent: _getSongsBy(ItemSortBy.playCount, viewId),
      MusicShelfKind.favoriteArtists: _getFavorites(MusicKind.artists, viewId),
      MusicShelfKind.favoriteAlbums: _getFavorites(MusicKind.albums, viewId),
      MusicShelfKind.favoriteSongs: _getFavorites(MusicKind.songs, viewId),
    };
    Exception? failure;
    final shelves = await Future.wait([
      for (final MapEntry(key: kind, value: request) in requests.entries)
        request.then<MusicShelf?>((items) => MusicShelf(kind: kind, items: items)).onError<Exception>((error, stack) {
          _logger.error('Shelf ${kind.name} failed', error, stack);
          failure = error;
          return null;
        }),
    ]);
    final loaded = shelves.nonNulls.toList();
    if (loaded.isEmpty) {
      throw failure!;
    }

    return [...loaded.where((shelf) => shelf.items.isNotEmpty)];
  }

  /// The page is useful without its extras, so only the album and its tracks may fail it.
  Future<AlbumPage> getAlbum(String id) async {
    final similar = _optional(_library.getSimilar(id));
    final videos = _optional(
      _getItems(
        kind: BaseItemKind.musicVideo,
        albumIds: [id],
        sortBy: const [ItemSortBy.sortName],
        order: SortOrder.ascending,
      ),
    );
    final tracks = _getTracks(id)..ignore();
    final album = await _library.getItem(id);
    final artist = album.mainArtist;
    final more = artist == null
        ? const <BaseItemDto>[]
        : await _optional(
            _getItems(
              kind: BaseItemKind.musicAlbum,
              albumArtistIds: [artist.id!],
              excludeItemIds: [id],
              sortBy: _newestFirst,
              order: SortOrder.descending,
            ),
          );
    return AlbumPage(
      album: album,
      tracks: await tracks,
      moreFromArtist: more,
      similar: await similar,
      videos: await videos,
    );
  }

  Future<ArtistPage> getArtist(String id) async {
    final albums = _optional(
      _getItems(
        kind: BaseItemKind.musicAlbum,
        albumArtistIds: [id],
        sortBy: _newestFirst,
        order: SortOrder.descending,
        limit: artistAlbumLimit,
      ),
    );
    final appearsOn = _optional(
      _getItems(
        kind: BaseItemKind.musicAlbum,
        contributingArtistIds: [id],
        sortBy: _newestFirst,
        order: SortOrder.descending,
        limit: artistAlbumLimit,
      ),
    );
    final songs = _optional(
      _getItems(
        kind: BaseItemKind.audio,
        artistIds: [id],
        sortBy: const [ItemSortBy.playCount, ItemSortBy.name],
        order: SortOrder.descending,
        limit: artistSongLimit,
      ),
    );
    final videos = _optional(
      _getItems(
        kind: BaseItemKind.musicVideo,
        artistIds: [id],
        sortBy: const [ItemSortBy.sortName],
        order: SortOrder.ascending,
      ),
    );
    final similar = _optional(_library.getSimilar(id));
    return ArtistPage(
      artist: await _library.getItem(id),
      songs: await songs,
      albums: await albums,
      appearsOn: await appearsOn,
      videos: await videos,
      similar: await similar,
    );
  }

  /// The songs that play when someone plays [item] as a whole. An audiobook goes on with the files after it.
  Future<List<BaseItemDto>> getSongs(BaseItemDto item, {bool isShuffled = false}) async {
    if (item.isSong) {
      return [item];
    }

    if (item.type == BaseItemKind.audioBook) {
      return [item, ...await _optional(_library.getFollowing(item))];
    }

    final id = item.id!;
    if (item.type == BaseItemKind.playlist && !isShuffled) {
      return (await _client.playlist.getPlaylistItems(
        playlistId: id,
        limit: queueLimit,
        enableImageTypes: _images,
        imageTypeLimit: 1,
      )).items;
    }

    final isArtist = item.type == BaseItemKind.musicArtist;
    final isGenre = item.type == BaseItemKind.musicGenre;
    return _getItems(
      kind: BaseItemKind.audio,
      parentId: isArtist || isGenre ? null : id,
      artistIds: isArtist ? [id] : null,
      genreIds: isGenre ? [id] : null,
      sortBy: isShuffled ? const [ItemSortBy.random] : (item.type == BaseItemKind.musicAlbum ? _asOnAlbum : _byAlbum),
      order: SortOrder.ascending,
      limit: queueLimit,
    );
  }

  /// The same songs for playing them mixed. What fits in the queue comes in its own order and is mixed there, so that it
  /// can be undone. From anything longer the server picks.
  Future<List<BaseItemDto>> getSongsToMix(BaseItemDto item) async {
    if (item.type == BaseItemKind.musicAlbum || item.type == BaseItemKind.playlist) {
      final songs = await getSongs(item);
      if (songs.length < queueLimit) {
        return songs;
      }
    }

    return getSongs(item, isShuffled: true);
  }

  /// As many of a list as fit in the queue, picked by the server.
  Future<List<BaseItemDto>> pick(MusicQuery query) async =>
      (await _getPage(query.copyWith(sort: MusicSort.random), start: 0, limit: queueLimit)).items;

  /// Songs that go with this one, or with this album, artist or genre. A song comes first in its own.
  Future<List<BaseItemDto>> getMix(BaseItemDto item) async => (await _client.instantMix.getInstantMixFromItem(
    itemId: item.id!,
    limit: mixLimit,
    enableImageTypes: _images,
    imageTypeLimit: 1,
  )).items;

  /// Null when the song has none.
  Future<Lyrics?> getLyrics(String songId) async {
    try {
      return Lyrics.read(await _client.lyric.getLyrics(itemId: songId));
    } on RequestRejected catch (error) {
      if (error.statusCode == 404) {
        return null;
      }

      rethrow;
    }
  }

  /// What comes after a song on its album.
  Future<List<BaseItemDto>> getFollowing(BaseItemDto song) async {
    if (song.albumId case final String album) {
      final tracks = await _getTracks(album);
      return [...tracks.skipWhile((track) => track.id != song.id).skip(1)];
    }

    return const [];
  }

  Future<List<BaseItemDto>> _getTracks(String albumId) => _getItems(
    kind: BaseItemKind.audio,
    parentId: albumId,
    sortBy: _asOnAlbum,
    order: SortOrder.ascending,
    limit: null,
  );

  Future<List<BaseItemDto>> _getSongsBy(ItemSortBy field, String viewId) => _getItems(
    kind: BaseItemKind.audio,
    parentId: viewId,
    filters: const [ItemFilter.isPlayed],
    sortBy: [field],
    order: SortOrder.descending,
  );

  Future<List<BaseItemDto>> _getFavorites(MusicKind kind, String viewId) async => (await _getPage(
    MusicQuery(
      kind,
      parentId: viewId,
      sort: kind == MusicKind.songs ? MusicSort.title : MusicSort.name,
      choices: const FilterChoices().toggle(FilterGroup.liked, FilterChoice.liked.name),
    ),
    start: 0,
    limit: shelfLimit,
  )).items;

  Future<List<BaseItemDto>> _getItems({
    required BaseItemKind kind,
    required List<ItemSortBy> sortBy,
    required SortOrder order,
    String? parentId,
    List<String>? artistIds,
    List<String>? albumArtistIds,
    List<String>? contributingArtistIds,
    List<String>? albumIds,
    List<String>? genreIds,
    List<String>? excludeItemIds,
    List<ItemFilter>? filters,
    int? limit = shelfLimit,
  }) async => (await _client.library.getItems(
    includeItemTypes: [kind],
    recursive: true,
    parentId: parentId,
    artistIds: artistIds,
    albumArtistIds: albumArtistIds,
    contributingArtistIds: contributingArtistIds,
    albumIds: albumIds,
    genreIds: genreIds,
    excludeItemIds: excludeItemIds,
    filters: filters,
    sortBy: sortBy,
    sortOrder: [order],
    enableImageTypes: _images,
    imageTypeLimit: 1,
    enableTotalRecordCount: false,
    limit: limit,
  )).items;

  Future<List<BaseItemDto>> _optional(Future<List<BaseItemDto>> request) => request.onError<Exception>((error, stack) {
    _logger.error('Part of the page failed', error, stack);
    return const [];
  });

  static List<T>? _unlessEmpty<T>(Iterable<T> values) => values.isEmpty ? null : [...values];
}

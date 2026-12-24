import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../once.dart';
import 'item_filters.dart';
import 'item_query.dart';
import 'name_range.dart';
import 'paged_list.dart';

/// The pictures cards can show.
const cardImages = [ImageType.primary, ImageType.backdrop, ImageType.thumb, ImageType.logo];

/// What cards show beyond what the server always sends, and what decides how high the title is on the page of an item.
const cardFields = [ItemFields.mediaSourceCount, ItemFields.taglines];

const _statusFilters = {
  FilterChoice.played: ItemFilter.isPlayed,
  FilterChoice.unplayed: ItemFilter.isUnplayed,
  FilterChoice.favorite: ItemFilter.isFavorite,
  FilterChoice.resumable: ItemFilter.isResumable,
};
const _seriesStatuses = {
  FilterChoice.continuing: SeriesStatus.continuing,
  FilterChoice.ended: SeriesStatus.ended,
  FilterChoice.unreleased: SeriesStatus.unreleased,
};
const _videoTypes = {
  FilterChoice.dvd: VideoType.dvd,
  FilterChoice.bluRay: VideoType.bluRay,
  FilterChoice.iso: VideoType.iso,
};

/// Turns an [ItemQuery] into requests.
class ItemSource {
  const ItemSource(this._client, {List<ItemFields> fields = cardFields}) : _fields = fields;

  final JellyfinClient _client;
  final List<ItemFields> _fields;

  PageLoader<BaseItemDto> pages(ItemQuery query) =>
      query.sort == ItemSort.random ? _shuffled(query) : (start, limit) => _getPage(query, start: start, limit: limit);

  /// The first few, without counting the rest.
  Future<List<BaseItemDto>> getFirst(ItemQuery query, {required int limit}) async =>
      (await _getPage(query, start: 0, limit: limit, isCounted: false)).items;

  /// Where a letter is in a list that is [ItemQuery.isInNameOrder].
  Future<int> findLetter(ItemQuery query, String letter) => placeOfLetter(
    letter,
    isAscending: query.direction == SortOrder.ascending,
    count: (names) => count(query, names: names),
  );

  /// Asked for no items at all, the server sends every person it has.
  Future<int> count(ItemQuery query, {NameRange? names}) async =>
      (await _getPage(query, start: 0, limit: 1, names: names)).total;

  /// The last episode watched of each series, newest first.
  Future<List<BaseItemDto>> getLastEpisodes({String? libraryId}) async {
    final page = await _client.library.getItems(
      parentId: libraryId,
      recursive: true,
      includeItemTypes: const [BaseItemKind.episode],
      filters: const [ItemFilter.isPlayed],
      sortBy: const [ItemSortBy.datePlayed],
      sortOrder: const [SortOrder.descending],
      limit: watchedEpisodeLimit,
      enableImages: false,
      enableTotalRecordCount: false,
    );
    final seen = <String?>{null};
    return [...page.items.where((episode) => seen.add(episode.seriesId))];
  }

  Future<List<String>> getSeriesIds(String libraryId) async {
    final page = await _client.library.getItems(
      parentId: libraryId,
      recursive: true,
      includeItemTypes: const [BaseItemKind.series],
      enableImages: false,
      enableUserData: false,
      enableTotalRecordCount: false,
    );
    return [for (final series in page.items) series.id!];
  }

  /// For what [pick] picks at random, or came with something else. The items stay the same ones when asked for again.
  Future<List<BaseItemDto>> Function() keep(Future<List<BaseItemDto>> Function() pick) {
    List<String>? picked;
    return () async {
      final items = picked == null ? await pick() : await getInOrder(picked!);
      picked = [for (final item in items) item.id!];
      return items;
    };
  }

  /// The server shuffles again for every page. So this asks once for the whole order, and keeps it.
  PageLoader<BaseItemDto> _shuffled(ItemQuery query) {
    final order = Once(() async => [for (final item in (await _getItems(query, isBare: true)).items) item.id!]);
    return (start, limit) async {
      final ids = await order.get();
      while (true) {
        final wanted = ids.skip(start).take(limit).toList();
        final found = await getInOrder(wanted);
        if (found.length == wanted.length) {
          return (items: found, total: ids.length);
        }

        // Some were deleted meanwhile. The rest moves up.
        final left = {for (final item in found) item.id};
        ids.removeWhere((id) => wanted.contains(id) && !left.contains(id));
      }
    };
  }

  /// Leaves out those that are gone.
  Future<List<BaseItemDto>> getInOrder(List<String> ids) async {
    final answers = await Future.wait([
      for (var start = 0; start < ids.length; start += idsPerRequest)
        _client.library.getItems(
          ids: [...ids.skip(start).take(idsPerRequest)],
          fields: _fields,
          enableImageTypes: cardImages,
          imageTypeLimit: 1,
          enableTotalRecordCount: false,
        ),
    ]);
    final found = {
      for (final answer in answers)
        for (final item in answer.items) item.id: item,
    };
    return [for (final id in ids) ?found[id]];
  }

  Future<({List<BaseItemDto> items, int total})> _getPage(
    ItemQuery query, {
    required int start,
    required int limit,
    bool isCounted = true,
    NameRange? names,
  }) async {
    final isFavorite = query.filters.contains(ItemFilter.isFavorite) ? true : null;
    final (:first, :before) = names ?? namesWith(query.startsWith);
    final result = await switch (query.listedApart) {
      BaseItemKind.genre => _client.genre.getGenres(
        searchTerm: query.term,
        parentId: query.parentId,
        includeItemTypes: _unlessEmpty(query.containing),
        isFavorite: isFavorite,
        nameStartsWith: first,
        nameLessThan: before,
        startIndex: start,
        limit: limit,
      ),
      BaseItemKind.studio => _client.studio.getStudios(
        searchTerm: query.term,
        parentId: query.parentId,
        includeItemTypes: _unlessEmpty(query.containing),
        isFavorite: isFavorite,
        nameStartsWith: first,
        nameLessThan: before,
        enableImageTypes: cardImages,
        imageTypeLimit: 1,
        startIndex: start,
        limit: limit,
      ),
      BaseItemKind.person => _client.person.getPersons(
        searchTerm: query.term,
        parentId: query.parentId,
        personTypes: _unlessEmpty(query.jobs.map((job) => job.value)),
        isFavorite: isFavorite,
        nameStartsWith: first,
        nameLessThan: before,
        enableImageTypes: cardImages,
        imageTypeLimit: 1,
        startIndex: start,
        limit: limit,
      ),
      BaseItemKind.musicArtist => _client.artist.getArtists(
        searchTerm: query.term,
        parentId: query.parentId,
        isFavorite: isFavorite,
        nameStartsWith: first,
        nameLessThan: before,
        enableImageTypes: cardImages,
        imageTypeLimit: 1,
        startIndex: start,
        limit: limit,
      ),
      _ => _getItems(query, start: start, limit: limit, isCounted: isCounted, names: names),
    };
    return (items: result.items, total: result.totalRecordCount ?? result.items.length);
  }

  /// A bare answer has little more than ids, because it may have thousands of them.
  Future<BaseItemDtoQueryResult> _getItems(
    ItemQuery query, {
    int? start,
    int? limit,
    bool isCounted = true,
    bool isBare = false,
    NameRange? names,
  }) {
    final choices = query.choices;
    final (:first, :before) = names ?? namesWith(query.startsWith);
    final availability = _availability(query);
    bool? chosen(FilterChoice choice) => choices.has(choice) ? true : null;
    List<T>? all<T>(Map<FilterChoice, T> values) => _unlessEmpty([
      for (final MapEntry(:key, :value) in values.entries)
        if (choices.has(key)) value,
    ]);
    return _client.library.getItems(
      searchTerm: query.term,
      parentId: query.parentId,
      recursive: query.isRecursive,
      includeItemTypes: _unlessEmpty(query.kinds),
      // Folders come before what lies beside them.
      sortBy: [if (!query.isRecursive) ItemSortBy.isFolder, ...query.sort.fieldsFor(query.kinds)],
      sortOrder: [if (!query.isRecursive) SortOrder.ascending, query.direction],
      filters: _unlessEmpty({...query.filters, ...?all(_statusFilters)}),
      seriesStatus: all(_seriesStatuses),
      isMissing: availability.isMissing,
      isUnaired: availability.isUnaired,
      parentIndexNumber: choices.has(FilterChoice.special) ? specialsSeason : null,
      hasSubtitles: chosen(FilterChoice.subtitles),
      hasTrailer: chosen(FilterChoice.trailers),
      hasSpecialFeature: chosen(FilterChoice.extras),
      hasThemeSong: chosen(FilterChoice.themeSongs),
      hasThemeVideo: chosen(FilterChoice.themeVideos),
      isHd: choices.has(FilterChoice.sd) ? false : chosen(FilterChoice.hd),
      is4K: chosen(FilterChoice.uhd),
      is3D: chosen(FilterChoice.threeD),
      videoTypes: all(_videoTypes),
      genres: _unlessEmpty(choices[FilterGroup.genres]),
      studios: _unlessEmpty(choices[FilterGroup.studios]),
      years: _unlessEmpty(choices[FilterGroup.years].map(int.parse)),
      officialRatings: _unlessEmpty(choices[FilterGroup.ratings]),
      tags: _unlessEmpty({...query.tags, ...choices[FilterGroup.tags]}),
      audioLanguages: _unlessEmpty(choices[FilterGroup.audio]),
      subtitleLanguages: _unlessEmpty(choices[FilterGroup.subtitles]),
      nameStartsWith: first,
      nameLessThan: before,
      genreIds: _unlessEmpty(query.genreIds),
      studioIds: _unlessEmpty(query.studioIds),
      personIds: _unlessEmpty(query.personIds),
      artistIds: _unlessEmpty(query.artistIds),
      albumArtistIds: _unlessEmpty(query.albumArtistIds),
      collapseBoxSetItems: query.isAboutSubject ? false : null,
      fields: isBare ? null : _fields,
      enableImages: isBare ? false : null,
      enableUserData: isBare ? false : null,
      enableImageTypes: isBare ? null : cardImages,
      imageTypeLimit: isBare ? null : 1,
      enableTotalRecordCount: isCounted ? null : false,
      startIndex: start,
      limit: limit,
    );
  }

  /// Episodes the server only knows of are left out unless someone asks for them.
  static ({bool? isMissing, bool? isUnaired}) _availability(ItemQuery query) {
    if (query.kinds.singleOrNull != BaseItemKind.episode) {
      return (isMissing: null, isUnaired: null);
    }

    return switch ((query.choices.has(FilterChoice.missing), query.choices.has(FilterChoice.unaired))) {
      (false, false) => (isMissing: false, isUnaired: null),
      (true, false) => (isMissing: true, isUnaired: false),
      (false, true) => (isMissing: null, isUnaired: true),
      (true, true) => (isMissing: true, isUnaired: null),
    };
  }

  static List<T>? _unlessEmpty<T>(Iterable<T> values) => values.isEmpty ? null : [...values];
}

import 'package:jellyfin_api/jellyfin_api.dart';

import 'item_filters.dart';

/// The orders a list can be shown in. [order] is the direction that is useful first.
enum ItemSort {
  name([ItemSortBy.sortName], SortOrder.ascending),
  added([ItemSortBy.dateCreated, ItemSortBy.sortName], SortOrder.descending),
  episodeAdded([ItemSortBy.dateLastContentAdded, ItemSortBy.sortName], SortOrder.descending),
  released([ItemSortBy.productionYear, ItemSortBy.premiereDate, ItemSortBy.sortName], SortOrder.descending),
  rating([ItemSortBy.communityRating, ItemSortBy.sortName], SortOrder.descending),
  critics([ItemSortBy.criticRating, ItemSortBy.sortName], SortOrder.descending),
  played([ItemSortBy.datePlayed, ItemSortBy.sortName], SortOrder.descending),
  plays([ItemSortBy.playCount, ItemSortBy.sortName], SortOrder.descending),
  runtime([ItemSortBy.runtime, ItemSortBy.sortName], SortOrder.ascending),
  ageRating([ItemSortBy.officialRating, ItemSortBy.sortName], SortOrder.ascending),
  number([ItemSortBy.indexNumber, ItemSortBy.sortName], SortOrder.ascending),
  random([ItemSortBy.random], SortOrder.ascending);

  const ItemSort(this._fields, this.order);

  /// Finds the order a list was left in, also by an official app, which adds other fields behind the first.
  static ItemSort? fromField(ItemSortBy first, List<BaseItemKind> kinds) =>
      values.where((sort) => sort.fieldsFor(kinds).first == first).firstOrNull;

  final List<ItemSortBy> _fields;
  final SortOrder order;

  /// Episodes stay with their series, and a series was played when one of its episodes was.
  List<ItemSortBy> fieldsFor(List<BaseItemKind> kinds) => [
    for (final field in _fields)
      ...switch (field) {
        ItemSortBy.sortName when kinds.contains(BaseItemKind.episode) => [ItemSortBy.seriesSortName, field],
        ItemSortBy.datePlayed when kinds.singleOrNull == BaseItemKind.series => [ItemSortBy.seriesDatePlayed],
        _ => [field],
      },
  ];
}

const _titleSorts = {ItemSort.rating, ItemSort.added, ItemSort.released, ItemSort.ageRating, ItemSort.random};
const _videoSorts = {
  ItemSort.added,
  ItemSort.played,
  ItemSort.plays,
  ItemSort.released,
  ItemSort.runtime,
  ItemSort.ageRating,
  ItemSort.random,
};
const _bookSorts = {ItemSort.added, ItemSort.played, ItemSort.released, ItemSort.number, ItemSort.random};
const _folderSorts = {..._videoSorts, ItemSort.rating};

/// The orders that say something about each kind. A list of several kinds has those of all of them.
const _sortsByKind = {
  BaseItemKind.movie: {..._folderSorts, ItemSort.critics},
  BaseItemKind.series: {..._titleSorts, ItemSort.episodeAdded, ItemSort.played},
  BaseItemKind.episode: _folderSorts,
  BaseItemKind.boxSet: _titleSorts,
  BaseItemKind.video: _videoSorts,
  BaseItemKind.musicVideo: _videoSorts,
  BaseItemKind.trailer: _videoSorts,
  BaseItemKind.book: _bookSorts,
  BaseItemKind.audioBook: {..._bookSorts, ItemSort.runtime},
  BaseItemKind.playlist: {ItemSort.added, ItemSort.released, ItemSort.runtime, ItemSort.random},
  BaseItemKind.genre: <ItemSort>{},
  BaseItemKind.studio: <ItemSort>{},
  BaseItemKind.person: <ItemSort>{},
  BaseItemKind.musicArtist: <ItemSort>{},
};
const _otherSorts = {ItemSort.added, ItemSort.random};

const _subjectFilters = {FilterGroup.genres, FilterGroup.years, FilterGroup.ratings, FilterGroup.tags};
const _videoFilters = {FilterGroup.status, ..._subjectFilters};
const _titleFilters = {
  ..._videoFilters,
  FilterGroup.features,
  FilterGroup.video,
  FilterGroup.studios,
  FilterGroup.audio,
  FilterGroup.subtitles,
};
const _filtersByKind = {
  BaseItemKind.movie: _titleFilters,
  BaseItemKind.series: {..._titleFilters, FilterGroup.seriesStatus},
  BaseItemKind.episode: {..._titleFilters, FilterGroup.episodes},
  BaseItemKind.boxSet: _videoFilters,
  BaseItemKind.video: _videoFilters,
  BaseItemKind.musicVideo: _videoFilters,
  BaseItemKind.trailer: _videoFilters,
  BaseItemKind.book: {..._videoFilters, FilterGroup.studios},
  BaseItemKind.audioBook: {..._videoFilters, FilterGroup.studios},
};

const _playable = [
  BaseItemKind.movie,
  BaseItemKind.episode,
  BaseItemKind.video,
  BaseItemKind.musicVideo,
  BaseItemKind.trailer,
  BaseItemKind.audioBook,
];

/// What someone settles down to, rather than looks for.
const _titles = {BaseItemKind.movie, BaseItemKind.series};

/// The server lists these in other ways than items that lie in a library.
const _listedApart = {BaseItemKind.genre, BaseItemKind.studio, BaseItemKind.person, BaseItemKind.musicArtist};

/// What a list of items asks the server for. Every list in the app is one of these.
class ItemQuery {
  const ItemQuery({
    this.parentId,
    this.kinds = const [],
    this.containing = const [],
    this.isRecursive = true,
    this.sort = ItemSort.name,
    this.order,
    this.filters = const {},
    this.choices = const FilterChoices(),
    this.startsWith,
    this.term,
    this.genreIds = const [],
    this.studioIds = const [],
    this.personIds = const [],
    this.jobs = const [],
    this.artistIds = const [],
    this.albumArtistIds = const [],
    this.tags = const [],
  });

  /// What a library or folder shows when it is opened.
  factory ItemQuery.inside(BaseItemDto parent) {
    final kinds = switch (parent.collectionType) {
      CollectionType.movies => const [BaseItemKind.movie],
      CollectionType.tvshows => const [BaseItemKind.series],
      CollectionType.boxsets => const [BaseItemKind.boxSet],
      CollectionType.playlists => const [BaseItemKind.playlist],
      CollectionType.musicvideos => const [BaseItemKind.musicVideo],
      CollectionType.books => const [BaseItemKind.book, BaseItemKind.audioBook],
      _ => const <BaseItemKind>[],
    };
    return ItemQuery(parentId: parent.id, kinds: kinds, isRecursive: kinds.isNotEmpty);
  }

  /// Everything of a genre or studio that can be watched or read.
  factory ItemQuery.about(BaseItemDto subject) => ItemQuery(
    genreIds: [if (subject.type == BaseItemKind.genre) subject.id!],
    studioIds: [if (subject.type == BaseItemKind.studio) subject.id!],
    kinds: const [
      BaseItemKind.movie,
      BaseItemKind.series,
      BaseItemKind.boxSet,
      BaseItemKind.video,
      BaseItemKind.book,
      BaseItemKind.audioBook,
    ],
  );

  final String? parentId;

  /// Empty for every kind.
  final List<BaseItemKind> kinds;

  /// For a list of genres or studios: only those with items of these kinds.
  final List<BaseItemKind> containing;

  /// Looks in folders inside the parent too.
  final bool isRecursive;
  final ItemSort sort;

  /// Null for the usual direction of [sort].
  final SortOrder? order;

  /// What the list is about, such as favourites. The viewer can only add to it with [choices].
  final Set<ItemFilter> filters;
  final FilterChoices choices;

  /// A letter, or `#` for names that start with something else.
  final String? startsWith;

  /// Words to search for. The best matches come first, whatever the [sort].
  final String? term;
  final List<String> genreIds;
  final List<String> studioIds;
  final List<String> personIds;

  /// For a list of people: only those who did this. Empty for everyone.
  final List<PersonKind> jobs;
  final List<String> artistIds;
  final List<String> albumArtistIds;
  final List<String> tags;

  /// The kind the server lists in a way of its own, or null for items that lie in libraries.
  BaseItemKind? get listedApart => kinds.where(_listedApart.contains).firstOrNull;

  /// The orders that mean something for these kinds, by name first. What was searched for has its own.
  List<ItemSort> get sorts {
    if (term != null) {
      return [sort];
    }

    final fitting = kinds.isEmpty ? _folderSorts : {for (final kind in kinds) ...(_sortsByKind[kind] ?? _otherSorts)};
    return [...ItemSort.values.where((sort) => sort == ItemSort.name || fitting.contains(sort))];
  }

  List<FilterGroup> get filterGroups {
    final fitting = kinds.isEmpty
        ? _videoFilters
        : {if (listedApart == null) FilterGroup.status, for (final kind in kinds) ...?_filtersByKind[kind]};
    return [...FilterGroup.values.where(fitting.contains)];
  }

  /// Whether this is about something else than a place. Films then come one by one, also on servers that fold
  /// those of a collection into one.
  bool get isAboutSubject =>
      term != null ||
      filters.isNotEmpty ||
      [genreIds, studioIds, personIds, artistIds, albumArtistIds, tags].any((values) => values.isNotEmpty);

  /// Whether this leaves out some of what lies in [parentId].
  bool get isNarrowed => isAboutSubject || !choices.isEmpty || startsWith != null;

  SortOrder get direction => order ?? sort.order;

  /// Whether each letter has one place in the list. Folders come before other things, so then it has two.
  bool get isInNameOrder => sort == ItemSort.name && (isRecursive || listedApart != null);

  /// What Play all plays. Null where that makes no sense, such as for a list of collections.
  ItemQuery? get playable {
    if (kinds.isNotEmpty && kinds.every(_playable.contains)) {
      return this;
    }

    final canBeOpened = kinds.isEmpty || kinds.contains(BaseItemKind.series) || kinds.contains(BaseItemKind.folder);
    if (parentId == null || isNarrowed || !canBeOpened) {
      return null;
    }

    final isSeries = kinds.singleOrNull == BaseItemKind.series;
    return ItemQuery(parentId: parentId, kinds: isSeries ? const [BaseItemKind.episode] : _playable);
  }

  /// Whether any one of these, at random, is something to watch tonight.
  bool get canSurprise => term == null && kinds.isNotEmpty && kinds.every(_titles.contains);

  /// The direction starts over with another [sort]. [startsWith] is a function so that null can clear it.
  ItemQuery copyWith({
    ItemSort? sort,
    SortOrder? order,
    Set<ItemFilter>? filters,
    FilterChoices? choices,
    String? Function()? startsWith,
  }) => ItemQuery(
    parentId: parentId,
    kinds: kinds,
    containing: containing,
    isRecursive: isRecursive,
    sort: sort ?? this.sort,
    order: order ?? (sort == null ? this.order : null),
    filters: filters ?? this.filters,
    choices: choices ?? this.choices,
    startsWith: startsWith == null ? this.startsWith : startsWith(),
    term: term,
    genreIds: genreIds,
    studioIds: studioIds,
    personIds: personIds,
    jobs: jobs,
    artistIds: artistIds,
    albumArtistIds: albumArtistIds,
    tags: tags,
  );
}

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../ports.dart';
import 'item_facts.dart';
import 'item_query.dart';
import 'item_source.dart';
import 'shelf.dart';

/// The kinds people can mark as favourites, in the order they are shown in.
const _favoriteKinds = [
  BaseItemKind.movie,
  BaseItemKind.series,
  BaseItemKind.season,
  BaseItemKind.episode,
  BaseItemKind.video,
  BaseItemKind.musicVideo,
  BaseItemKind.boxSet,
  BaseItemKind.playlist,
  BaseItemKind.studio,
  BaseItemKind.person,
  BaseItemKind.musicArtist,
  BaseItemKind.musicAlbum,
  BaseItemKind.audio,
  BaseItemKind.book,
  BaseItemKind.liveTvChannel,
  BaseItemKind.photoAlbum,
  BaseItemKind.photo,
];

/// The rows a library can be browsed by, apart from its long lists.
class Browse {
  Browse({required JellyfinClient client, required Logger logger})
    : _client = client,
      _logger = logger,
      _source = ItemSource(client);

  final JellyfinClient _client;
  final Logger _logger;
  final ItemSource _source;

  List<Shelf> getFavorites() => [
    for (final kind in _favoriteKinds)
      _ofKind(
        kind,
        ItemQuery(kinds: [kind], filters: const {ItemFilter.isFavorite}),
        limit: shelfLimit,
      ),
  ];

  /// What to watch next in one library.
  Future<List<Shelf>> getSuggestions(BaseItemDto view) async => switch (view.collectionType) {
    CollectionType.movies => [
      _resume(view, const [BaseItemKind.movie]),
      _latest(view, const [BaseItemKind.movie]),
      ...await _getRecommendations(view),
    ],
    CollectionType.tvshows => [
      _resume(view, const [BaseItemKind.episode]),
      _nextUp(view),
      _latest(view, const [BaseItemKind.episode]),
    ],
    CollectionType.books => [
      _resume(view, const [BaseItemKind.book], kind: ShelfKind.continueReading, media: MediaType.book),
      _resume(view, const [BaseItemKind.audioBook], kind: ShelfKind.continueListening, media: MediaType.audio),
      _latest(view, const []),
    ],
    CollectionType.musicvideos => [
      _latest(view, const [BaseItemKind.musicVideo]),
      _played(view, ShelfKind.playedOften, ItemSort.plays),
      _played(view, ShelfKind.playedLast, ItemSort.played),
    ],
    _ => [_resume(view, const []), _nextUp(view), _latest(view, const [])],
  };

  /// One row for each genre, with a few items picked at random.
  Future<List<Shelf>> getGenres(BaseItemDto view) async {
    final kinds = ItemQuery.inside(view).kinds;
    final genres = await _client.genre.getGenres(
      parentId: view.id,
      includeItemTypes: kinds,
      enableTotalRecordCount: false,
    );
    return [
      for (final genre in genres.items)
        _genre(genre, ItemQuery(parentId: view.id, kinds: kinds, genreIds: [genre.id!])),
    ];
  }

  Shelf _genre(BaseItemDto genre, ItemQuery query) => _shelf(
    ShelfKind.genre,
    id: genre.id!,
    name: genre.name,
    subject: genre,
    all: query,
    isLazy: true,
    load: _source.keep(() => _source.getFirst(query.copyWith(sort: ItemSort.random), limit: genreShelfLimit)),
  );

  /// Episodes the server expects, one row for each day.
  Future<List<Shelf>> getUpcoming(BaseItemDto view) async {
    final episodes = await _client.show.getUpcomingEpisodes(
      parentId: view.id,
      limit: upcomingEpisodeLimit,
      enableImageTypes: cardImages,
      imageTypeLimit: 1,
    );
    final days = <DateTime, List<BaseItemDto>>{};
    for (final episode in episodes.items) {
      if (episode.premiereDay case final DateTime day) {
        days.putIfAbsent(day, () => []).add(episode);
      }
    }
    return [
      for (final MapEntry(key: day, value: items) in days.entries)
        _shelf(ShelfKind.day, id: day.toIso8601String(), day: day, load: _source.keep(() async => items)),
    ];
  }

  Shelf _resume(
    BaseItemDto view,
    List<BaseItemKind> kinds, {
    ShelfKind kind = ShelfKind.continueWatching,
    MediaType media = MediaType.video,
  }) => _shelf(
    kind,
    view: view,
    load: () async => (await _client.library.getResumeItems(
      parentId: view.id,
      includeItemTypes: kinds,
      mediaTypes: [media],
      limit: shelfLimit,
      fields: cardFields,
      enableImageTypes: cardImages,
      imageTypeLimit: 1,
      enableTotalRecordCount: false,
    )).items,
  );

  Shelf _nextUp(BaseItemDto view) => _shelf(
    ShelfKind.nextUp,
    view: view,
    load: () async => (await _client.show.getNextUp(
      parentId: view.id,
      limit: nextUpLimit,
      enableResumable: false,
      fields: cardFields,
      enableImageTypes: cardImages,
      imageTypeLimit: 1,
      enableTotalRecordCount: false,
    )).items,
  );

  Shelf _latest(BaseItemDto view, List<BaseItemKind> kinds) => _shelf(
    ShelfKind.latest,
    view: view,
    load: () => _client.library.getLatestMedia(
      parentId: view.id,
      includeItemTypes: kinds,
      limit: shelfLimit,
      fields: cardFields,
      enableImageTypes: cardImages,
      imageTypeLimit: 1,
    ),
  );

  Shelf _played(BaseItemDto view, ShelfKind kind, ItemSort sort) {
    final query = ItemQuery.inside(view).copyWith(sort: sort, filters: const {ItemFilter.isPlayed});
    return _shelf(
      kind,
      view: view,
      load: () => _source.getFirst(query, limit: shelfLimit),
    );
  }

  /// The other rows are of use without these, so failing is not fatal.
  Future<List<Shelf>> _getRecommendations(BaseItemDto view) async {
    try {
      final recommendations = await _client.movie.getMovieRecommendations(
        parentId: view.id,
        fields: cardFields,
        categoryLimit: recommendationLimit,
        itemLimit: shelfLimit,
      );
      return [
        for (final (index, recommendation) in recommendations.indexed)
          _shelf(
            switch (recommendation.recommendationType) {
              RecommendationType.similarToLikedItem => ShelfKind.becauseLiked,
              RecommendationType.hasDirectorFromRecentlyPlayed ||
              RecommendationType.hasLikedDirector => ShelfKind.directedBy,
              RecommendationType.hasActorFromRecentlyPlayed || RecommendationType.hasLikedActor => ShelfKind.starring,
              _ => ShelfKind.becauseWatched,
            },
            // Two can be about the same film.
            id: 'recommendation $index',
            name: recommendation.baselineItemName,
            load: _source.keep(() async => recommendation.items),
          ),
      ];
    } on Exception catch (error, stack) {
      _logger.error('Could not get recommendations', error, stack);
      return const [];
    }
  }

  Shelf _ofKind(BaseItemKind kind, ItemQuery query, {required int limit}) => _shelf(
    ShelfKind.itemKind,
    id: kind.value,
    all: query,
    limit: limit,
    load: () => _source.getFirst(query, limit: limit),
  );

  Shelf _shelf(
    ShelfKind kind, {
    required Future<List<BaseItemDto>> Function() load,
    String? id,
    String? name,
    BaseItemDto? view,
    BaseItemDto? subject,
    ItemQuery? all,
    int? limit,
    DateTime? day,
    bool isLazy = false,
  }) => Shelf(
    id: id ?? kind.name,
    kind: kind,
    name: name,
    view: view,
    subject: subject,
    all: all,
    limit: limit,
    day: day,
    isLazy: isLazy,
    load: load,
    logger: _logger,
  );
}

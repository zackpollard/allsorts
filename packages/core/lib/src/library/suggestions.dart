import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import 'item_abilities.dart';
import 'item_facts.dart';
import 'item_source.dart';
import 'shelf.dart';

/// Titles like one that someone watched or liked, or with a person they like.
class Suggestion {
  const Suggestion(this.kind, {required this.items, this.name});

  final ShelfKind kind;

  /// The title or person it is based on.
  final String? name;
  final List<BaseItemDto> items;
}

/// Leaves out what someone has seen or started, what is [known] and what an earlier one has. A row that is short of
/// titles after that is no help to anybody.
List<Suggestion> siftSuggestions(Iterable<Suggestion> suggestions, {Set<String> known = const {}}) {
  final seen = {...known};
  final sifted = <Suggestion>[];
  for (final Suggestion(:kind, :name, :items) in suggestions) {
    final fresh = [...items.where((item) => !item.isPlayed && !item.isInProgress && !seen.contains(item.id))];
    if (fresh.length < suggestionMinimum) {
      continue;
    }

    seen.addAll([for (final item in fresh) item.id!]);
    sifted.add(Suggestion(kind, name: name, items: fresh));
  }
  return sifted;
}

/// The first of each list, then the second of each, and so on.
List<T> _inTurns<T>(List<List<T>> lists) => [
  for (var i = 0; lists.any((list) => i < list.length); i++)
    for (final list in lists) ?list.elementAtOrNull(i),
];

/// Finds out what someone could watch next.
class Suggestions {
  Suggestions(JellyfinClient client) : _client = client, _source = ItemSource(client);

  final JellyfinClient _client;
  final ItemSource _source;

  /// Films and series in turns, for the home screen with [views] on it. The [hidden] libraries have no part in them.
  Future<List<Suggestion>> getForHome(List<BaseItemDto> views, {List<String> hidden = const []}) async {
    // One without a type can have both.
    List<String> withType(CollectionType type) => [
      for (final view in views)
        if (view.type != BaseItemKind.channel && (view.collectionType ?? type) == type) view.id!,
    ];
    final lists = await Future.wait([
      for (final id in withType(CollectionType.movies)) getFilms(id),
      getSeries(withType(CollectionType.tvshows), hidden: hidden),
    ]);
    return siftSuggestions(_inTurns(lists)).take(homeSuggestionLimit).toList();
  }

  /// Like the series watched last. The server has none of its own for series.
  ///
  /// It looks for likeness in all libraries, so what is in [hidden] ones has to be taken out again.
  Future<List<Suggestion>> getSeries(List<String> libraryIds, {List<String> hidden = const []}) async {
    final watched = _inTurns(await Future.wait([for (final id in libraryIds) _source.getLastEpisodes(libraryId: id)]));
    final last = [...watched.take(suggestedSeriesLimit)];
    if (last.isEmpty) {
      return const [];
    }

    final hiddenSeries = await Future.wait([for (final id in hidden) _source.getSeriesIds(id)]);
    final found = await Future.wait([
      for (final episode in last)
        _client.library.getSimilarItems(itemId: episode.seriesId!, limit: shelfLimit, fields: cardFields),
    ]);
    return siftSuggestions(
      [
        for (final (index, page) in found.indexed)
          Suggestion(ShelfKind.becauseWatched, name: last[index].seriesName, items: page.items),
      ],
      known: {for (final episode in watched) episode.seriesId!, for (final ids in hiddenSeries) ...ids},
    );
  }

  /// For the films in a library. The server makes these.
  Future<List<Suggestion>> getFilms(String libraryId) async {
    final recommendations = await _client.movie.getMovieRecommendations(
      parentId: libraryId,
      fields: cardFields,
      categoryLimit: recommendationLimit,
      itemLimit: shelfLimit,
    );
    return [
      for (final recommendation in recommendations)
        Suggestion(
          switch (recommendation.recommendationType) {
            RecommendationType.similarToLikedItem => ShelfKind.becauseLiked,
            RecommendationType.hasDirectorFromRecentlyPlayed ||
            RecommendationType.hasLikedDirector => ShelfKind.directedBy,
            RecommendationType.hasActorFromRecentlyPlayed || RecommendationType.hasLikedActor => ShelfKind.starring,
            _ => ShelfKind.becauseWatched,
          },
          name: recommendation.baselineItemName,
          items: recommendation.items,
        ),
    ];
  }
}

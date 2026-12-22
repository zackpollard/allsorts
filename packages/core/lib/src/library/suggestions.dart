import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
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

/// Finds out what someone could watch next.
class Suggestions {
  const Suggestions(this._client);

  final JellyfinClient _client;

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

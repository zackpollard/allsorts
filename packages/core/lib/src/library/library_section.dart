import 'package:jellyfin_api/jellyfin_api.dart';

import 'item_query.dart';

/// The ways to look at a library, each a tab of its own.
enum LibrarySection {
  films('movies'),
  series('series'),
  musicVideos('musicvideos'),
  folders('folders'),
  suggestions('suggestions'),
  upcoming('upcoming'),
  mixed('mixed'),
  favorites('favorites'),
  episodes('episodes'),
  collections('collections'),
  genres('genres'),
  studios('studios'),
  playlists('playlists'),
  books('books'),
  authors('authors');

  const LibrarySection(this.stored);

  /// What the official apps call it.
  final String stored;

  /// Those of a library, starting with the one it opens on unless someone chose another.
  static List<LibrarySection> of(BaseItemDto view) => switch (view.collectionType) {
    CollectionType.movies => const [films, suggestions, favorites, collections, genres, studios, playlists],
    CollectionType.tvshows => const [
      series,
      suggestions,
      upcoming,
      favorites,
      episodes,
      genres,
      studios,
      collections,
      playlists,
    ],
    CollectionType.boxsets => const [collections, favorites, genres],
    CollectionType.playlists => const [playlists, favorites],
    CollectionType.musicvideos => const [musicVideos, suggestions, folders, playlists],
    CollectionType.books => const [folders, books, authors, suggestions, genres, collections, favorites],
    CollectionType.unknown || null => const [folders, suggestions, mixed, collections, playlists],
    _ => const [folders],
  };

  /// The setting that holds which one a library opens on. There is only ever one for live TV.
  static String startSettingFor(BaseItemDto view) =>
      view.collectionType == CollectionType.livetv ? 'landing-livetv' : 'landing-${view.id}';

  /// The list it shows. Null for those that show rows.
  ItemQuery? queryFor(BaseItemDto view) {
    final inside = ItemQuery.inside(view);
    ItemQuery of(List<BaseItemKind> kinds) => ItemQuery(parentId: view.id, kinds: kinds);
    return switch (this) {
      films => of(const [BaseItemKind.movie]),
      series => of(const [BaseItemKind.series]),
      musicVideos => of(const [BaseItemKind.musicVideo]),
      episodes => of(const [BaseItemKind.episode]),
      mixed => of(const [BaseItemKind.movie, BaseItemKind.series]),
      collections => of(const [BaseItemKind.boxSet]),
      playlists => of(const [BaseItemKind.playlist]),
      books => inside,
      authors => ItemQuery(parentId: view.id, kinds: const [BaseItemKind.person], jobs: const [PersonKind.author]),
      favorites => inside.copyWith(filters: const {ItemFilter.isFavorite}),
      studios => ItemQuery(parentId: view.id, kinds: const [BaseItemKind.studio], containing: inside.kinds),
      folders => ItemQuery(parentId: view.id, isRecursive: false),
      suggestions || upcoming || genres => null,
    };
  }

  /// What the choices for this list are kept under, as in the official apps.
  String settingsNameFor(BaseItemDto view) => switch (this) {
    collections when view.collectionType == CollectionType.movies => '${view.id}-moviecollections',
    _ => '${view.id}-$stored',
  };
}

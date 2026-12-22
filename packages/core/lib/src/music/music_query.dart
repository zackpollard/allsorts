import 'package:jellyfin_api/jellyfin_api.dart';

/// The orders music can be shown in. [order] is the direction that is useful first.
enum MusicSort {
  name([ItemSortBy.sortName], SortOrder.ascending),

  /// The server's sort name of a song starts with its track number, so its title is another field.
  title([ItemSortBy.name], SortOrder.ascending),
  album([ItemSortBy.album, ItemSortBy.sortName], SortOrder.ascending),
  artist([ItemSortBy.artist, ItemSortBy.album, ItemSortBy.sortName], SortOrder.ascending),
  albumArtist([ItemSortBy.albumArtist, ItemSortBy.album, ItemSortBy.sortName], SortOrder.ascending),
  added([ItemSortBy.dateCreated, ItemSortBy.sortName], SortOrder.descending),
  released([
    ItemSortBy.productionYear,
    ItemSortBy.premiereDate,
    ItemSortBy.album,
    ItemSortBy.sortName,
  ], SortOrder.descending),
  rating([ItemSortBy.communityRating, ItemSortBy.sortName], SortOrder.descending),
  critics([ItemSortBy.criticRating, ItemSortBy.sortName], SortOrder.descending),
  played([ItemSortBy.datePlayed, ItemSortBy.sortName], SortOrder.descending),
  plays([ItemSortBy.playCount, ItemSortBy.sortName], SortOrder.descending),
  length([ItemSortBy.runtime, ItemSortBy.album, ItemSortBy.sortName], SortOrder.ascending),
  random([ItemSortBy.random], SortOrder.ascending);

  const MusicSort(this.fields, this.order);

  final List<ItemSortBy> fields;
  final SortOrder order;
}

/// The kinds of list in a music library, with the orders the server can put each in.
enum MusicKind {
  albums(
    BaseItemKind.musicAlbum,
    sorts: [
      MusicSort.name,
      MusicSort.albumArtist,
      MusicSort.released,
      MusicSort.added,
      MusicSort.rating,
      MusicSort.critics,
      MusicSort.random,
    ],
    hasFilters: true,
    hasLetters: true,
  ),
  albumArtists(BaseItemKind.musicArtist, hasFilters: true, hasLetters: true),
  artists(BaseItemKind.musicArtist, hasFilters: true, hasLetters: true),
  playlists(BaseItemKind.playlist),
  songs(
    BaseItemKind.audio,
    sorts: [
      MusicSort.album,
      MusicSort.title,
      MusicSort.artist,
      MusicSort.albumArtist,
      MusicSort.added,
      MusicSort.played,
      MusicSort.plays,
      MusicSort.released,
      MusicSort.length,
      MusicSort.random,
    ],
    hasFilters: true,
  ),
  genres(BaseItemKind.musicGenre);

  const MusicKind(this.item, {this.sorts = const [], this.hasFilters = false, this.hasLetters = false});

  final BaseItemKind item;

  /// The first one is where a list starts. Empty when there is only the order of names.
  final List<MusicSort> sorts;
  final bool hasFilters;
  final bool hasLetters;
}

/// What a list is narrowed down to.
class MusicFilter {
  const MusicFilter({this.isFavorites = false, this.genre, this.years = const [], this.rating, this.tag});

  final bool isFavorites;
  final String? genre;

  /// One year, or all of a decade.
  final List<int> years;
  final String? rating;
  final String? tag;

  bool get isEmpty => !isFavorites && genre == null && years.isEmpty && rating == null && tag == null;

  /// The texts are functions so that null can clear them.
  MusicFilter copyWith({
    bool? isFavorites,
    String? Function()? genre,
    List<int>? years,
    String? Function()? rating,
    String? Function()? tag,
  }) => MusicFilter(
    isFavorites: isFavorites ?? this.isFavorites,
    genre: genre == null ? this.genre : genre(),
    years: years ?? this.years,
    rating: rating == null ? this.rating : rating(),
    tag: tag == null ? this.tag : tag(),
  );
}

/// What a list of music asks the server for.
class MusicQuery {
  const MusicQuery(
    this.kind, {
    this.parentId,
    this.artistId,
    this.genreId,
    MusicSort? sort,
    this.isReversed = false,
    this.filter = const MusicFilter(),
    this.startsWith,
  }) : _sort = sort;

  final MusicKind kind;

  /// The library to look in. Null for all of them.
  final String? parentId;
  final String? artistId;
  final String? genreId;
  final MusicSort? _sort;

  /// Goes against the usual direction of [sort].
  final bool isReversed;
  final MusicFilter filter;

  /// A letter, or `#` for names that start with something else.
  final String? startsWith;

  MusicSort get sort => _sort ?? kind.sorts.firstOrNull ?? MusicSort.name;

  SortOrder get order => isReversed == (sort.order == SortOrder.ascending) ? SortOrder.descending : SortOrder.ascending;

  /// [startsWith] is a function so that null can clear it.
  MusicQuery copyWith({MusicSort? sort, bool? isReversed, MusicFilter? filter, String? Function()? startsWith}) =>
      MusicQuery(
        kind,
        parentId: parentId,
        artistId: artistId,
        genreId: genreId,
        sort: sort ?? this.sort,
        isReversed: isReversed ?? this.isReversed,
        filter: filter ?? this.filter,
        startsWith: startsWith == null ? this.startsWith : startsWith(),
      );
}

import 'package:jellyfin_api/jellyfin_api.dart';

/// The orders a list can be shown in. [order] is the direction that is useful first.
enum ItemSort {
  name([ItemSortBy.sortName], SortOrder.ascending),
  added([ItemSortBy.dateCreated, ItemSortBy.sortName], SortOrder.descending),
  released([ItemSortBy.premiereDate, ItemSortBy.productionYear, ItemSortBy.sortName], SortOrder.descending),
  rating([ItemSortBy.communityRating, ItemSortBy.sortName], SortOrder.descending);

  const ItemSort(this.fields, this.order);

  final List<ItemSortBy> fields;
  final SortOrder order;
}

/// What a list of items asks the server for. Every list in the app is one of these.
class ItemQuery {
  const ItemQuery({
    this.parentId,
    this.kinds = const [],
    this.isRecursive = true,
    this.sort = ItemSort.name,
    this.order,
    this.filters = const {},
    this.startsWith,
    this.genreIds = const [],
    this.studioIds = const [],
    this.personIds = const [],
    this.artistIds = const [],
    this.albumArtistIds = const [],
  });

  /// What a library or folder shows when it is opened.
  factory ItemQuery.inside(BaseItemDto parent) {
    final kind = switch (parent.collectionType) {
      CollectionType.movies => BaseItemKind.movie,
      CollectionType.tvshows => BaseItemKind.series,
      CollectionType.boxsets => BaseItemKind.boxSet,
      CollectionType.musicvideos => BaseItemKind.musicVideo,
      _ => null,
    };
    return ItemQuery(parentId: parent.id, kinds: [?kind], isRecursive: kind != null);
  }

  final String? parentId;

  /// Empty for every kind.
  final List<BaseItemKind> kinds;

  /// Looks in folders inside the parent too.
  final bool isRecursive;
  final ItemSort sort;

  /// Null for the usual direction of [sort].
  final SortOrder? order;
  final Set<ItemFilter> filters;

  /// A letter, or `#` for names that start with something else.
  final String? startsWith;
  final List<String> genreIds;
  final List<String> studioIds;
  final List<String> personIds;
  final List<String> artistIds;
  final List<String> albumArtistIds;

  /// The direction starts over with another [sort]. [startsWith] is a function so that null can clear it.
  ItemQuery copyWith({ItemSort? sort, SortOrder? order, Set<ItemFilter>? filters, String? Function()? startsWith}) =>
      ItemQuery(
        parentId: parentId,
        kinds: kinds,
        isRecursive: isRecursive,
        sort: sort ?? this.sort,
        order: order ?? (sort == null ? this.order : null),
        filters: filters ?? this.filters,
        startsWith: startsWith == null ? this.startsWith : startsWith(),
        genreIds: genreIds,
        studioIds: studioIds,
        personIds: personIds,
        artistIds: artistIds,
        albumArtistIds: albumArtistIds,
      );
}

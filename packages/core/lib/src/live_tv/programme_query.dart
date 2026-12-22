import 'package:jellyfin_api/jellyfin_api.dart';

/// The lists that programmes are divided into. A programme is in the first one that fits.
enum ProgrammeShelf {
  onNow,
  series(isMovie: false, isSports: false, isKids: false, isNews: false, isSeries: true),
  movies(isMovie: true),
  sports(isSports: true),
  kids(isKids: true),
  news(isNews: true);

  const ProgrammeShelf({this.isMovie, this.isSports, this.isKids, this.isNews, this.isSeries});

  final bool? isMovie;
  final bool? isSports;
  final bool? isKids;
  final bool? isNews;
  final bool? isSeries;
}

enum ProgrammeSort {
  start([ItemSortBy.startDate, ItemSortBy.sortName], SortOrder.ascending),
  name([ItemSortBy.sortName, ItemSortBy.startDate], SortOrder.ascending),
  rating([ItemSortBy.communityRating, ItemSortBy.sortName], SortOrder.descending),
  age([ItemSortBy.officialRating, ItemSortBy.sortName], SortOrder.ascending),
  released([ItemSortBy.productionYear, ItemSortBy.premiereDate, ItemSortBy.sortName], SortOrder.descending),
  runtime([ItemSortBy.runtime, ItemSortBy.sortName], SortOrder.ascending);

  const ProgrammeSort(this.fields, this.order);

  final List<ItemSortBy> fields;
  final SortOrder order;
}

/// What a long list of coming programmes asks the server for.
class ProgrammeQuery {
  const ProgrammeQuery({required this.shelf, this.from, this.to, this.sort = ProgrammeSort.start, this.genre});

  final ProgrammeShelf shelf;

  /// Null for everything still to come. That can take the server many seconds.
  final DateTime? from;
  final DateTime? to;
  final ProgrammeSort sort;
  final String? genre;

  /// The dates and the genre are functions, so that null can clear them.
  ProgrammeQuery copyWith({
    DateTime? Function()? from,
    DateTime? Function()? to,
    ProgrammeSort? sort,
    String? Function()? genre,
  }) => ProgrammeQuery(
    shelf: shelf,
    from: from == null ? this.from : from(),
    to: to == null ? this.to : to(),
    sort: sort ?? this.sort,
    genre: genre == null ? this.genre : genre(),
  );
}

/// Which channels a list shows.
enum ChannelFilter { all, favorites, movies, series, sports, kids, news }

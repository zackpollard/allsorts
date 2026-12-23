import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import 'outside_item.dart';

/// How it stands with a title or a season, in one quality.
enum Standing { free, declined, failed, waiting, approved, loading, partlyThere, there, blocked }

enum RequestStatus { waiting, approved, declined, failed, finished }

/// How far a download is. Without [progress] nobody knows.
typedef Download = ({double? progress, Duration? timeLeft, int episodes, bool isStuck});

class TitleRequest {
  const TitleRequest({
    required this.id,
    required this.title,
    required this.status,
    required this.is4k,
    required this.askerId,
    required this.askerName,
    required this.askedAt,
    required this.changedAt,
    this.seasons = const [],
  });

  final int id;
  final OutsideRef title;
  final RequestStatus status;
  final bool is4k;

  /// Not the id on our server.
  final int askerId;
  final String askerName;
  final DateTime askedAt;

  /// When it was decided, or arrived.
  final DateTime changedAt;
  final List<int> seasons;
}

/// How it stands with a title in one quality, as far as the last answer said. Lists say less than the page of a title:
/// they leave [requests] and [seasons] empty.
class Report {
  const Report({
    this.standing = Standing.free,
    this.download,
    this.requests = const [],
    this.seasons = const {},
    this.serverId,
    this.lastArrival,
  });

  final Standing standing;
  final Download? download;

  /// Newest first, of everybody.
  final List<TitleRequest> requests;

  /// By number. A season that is missing here is free.
  final Map<int, Standing> seasons;

  /// Which item of our server it is, as far as the service knows.
  final String? serverId;

  /// When a season of it was last complete.
  final DateTime? lastArrival;

  Report _having(Iterable<int> numbers) => Report(
    standing: standing,
    download: download,
    requests: requests,
    seasons: {
      ...seasons,
      for (final number in numbers)
        if (seasons[number] != Standing.partlyThere) number: Standing.there,
    },
    serverId: serverId,
    lastArrival: lastArrival,
  );
}

/// What a card says about both qualities. A film that is there only in 4K is there.
Report summarize(Report normal, Report in4k) =>
    normal.standing == Standing.free && in4k.standing == Standing.there ? in4k : normal;

/// A line in a list of requests.
typedef RequestEntry = ({TitleRequest request, Report report});

extension RequestStanding on RequestEntry {
  /// How it stands with what was asked for, which of a series can be less than there is of it.
  Standing get standing {
    final (:request, :report) = this;
    final seasons = [for (final number in request.seasons) report.seasons[number]];
    final isLoading = seasons.isEmpty ? report.download != null : seasons.contains(Standing.loading);
    return switch (request.status) {
      _ when seasons.isEmpty && report.standing == Standing.there => Standing.there,
      RequestStatus.waiting => Standing.waiting,
      RequestStatus.declined => Standing.declined,
      RequestStatus.failed => Standing.failed,
      RequestStatus.finished => Standing.there,
      RequestStatus.approved when seasons.isNotEmpty && seasons.every((season) => season == Standing.there) =>
        Standing.there,
      RequestStatus.approved when _hasCome => Standing.there,
      RequestStatus.approved => isLoading ? Standing.loading : Standing.approved,
    };
  }

  /// Older versions of the service leave a request for seasons approved once they are there. That the series is complete
  /// says nothing about specials, nor about a season that was approved since.
  bool get _hasCome =>
      report.standing == Standing.there &&
      !request.seasons.contains(specialsSeason) &&
      !(report.lastArrival?.isBefore(request.changedAt) ?? false);
}

/// A card, and how it stands with it.
typedef OutsideCard = ({BaseItemDto item, Report report});

/// Everything the page of a title shows.
class OutsideTitle {
  const OutsideTitle({
    required this.item,
    this.normal = const Report(),
    this.in4k = const Report(),
    this.seasons = const [],
    this.collection,
    this.canBeFetched = true,
    this.inLibrary,
  });

  /// Filled the way the server fills its own, with cast, genres and trailers.
  final BaseItemDto item;
  final Report normal;
  final Report in4k;

  /// Those that can exist on this server: with episodes, and specials only where it takes them. Specials come last.
  final List<BaseItemDto> seasons;

  /// The number of the collection a film belongs to.
  final int? collection;

  /// Sonarr finds a series only by its number at TheTVDB.
  final bool canBeFetched;

  /// Our own item, when this person can see it. Its page opens instead.
  final BaseItemDto? inLibrary;

  Report report({required bool is4k}) => is4k ? in4k : normal;

  /// With our own item for it, and the numbers of the seasons we have. The service can be behind on those, but it knows
  /// best when only some episodes are there.
  OutsideTitle foundAs(BaseItemDto? ours, {Iterable<int> ownSeasons = const []}) => OutsideTitle(
    item: item,
    normal: normal._having(ownSeasons),
    in4k: in4k,
    seasons: seasons,
    collection: collection,
    canBeFetched: canBeFetched,
    inLibrary: ours,
  );

  /// The seasons that can be asked for.
  List<int> openSeasons({required bool is4k}) => [
    for (final season in seasons)
      if (_isOpen(report(is4k: is4k).seasons[season.indexNumber])) season.indexNumber!,
  ];

  static bool _isOpen(Standing? standing) =>
      standing == null || standing == Standing.free || standing == Standing.declined;
}

/// How much more someone may ask for: films, or seasons.
class Allowance {
  const Allowance({this.limit, this.used = 0, this.days, this.nextOn});

  /// Null for as many as they like.
  final int? limit;
  final int used;

  /// Over how many days it is counted, back from now. Null for ever.
  final int? days;

  /// When it is used up, the day the next one is possible.
  final DateTime? nextOn;

  int? get left => switch (limit) {
    null => null,
    final limit => used < limit ? limit - used : 0,
  };

  bool allows(int count) => left == null || count <= left!;
}

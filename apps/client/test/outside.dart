import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

/// The day it is in these tests.
final today = DateTime(2026, 12, 22, 20);
final yesterday = today.subtract(const Duration(days: 1));

BaseItemDto newOutsideFilm({String name = 'Low Tide', DateTime? release}) => BaseItemDto.of(
  id: outsideId(OutsideKind.film, 11),
  type: BaseItemKind.movie,
  name: name,
  productionYear: release?.year ?? 2019,
  premiereDate: release,
);

BaseItemDto newOutsideSeries({String name = 'Harbour Lights'}) =>
    BaseItemDto.of(id: outsideId(OutsideKind.series, 12), type: BaseItemKind.series, name: name, productionYear: 2019);

/// With as many episodes as ten times its number, so that each says something else.
BaseItemDto newOutsideSeason(int number, {DateTime? release}) => BaseItemDto.of(
  type: BaseItemKind.season,
  name: number == 0 ? 'Specials' : 'Season $number',
  indexNumber: number,
  childCount: number == 0 ? 3 : number * 10,
  premiereDate: release,
);

const me = SeerrPerson(id: 1, serverUserId: 'u1', permissions: 32);
const decider = SeerrPerson(id: 1, serverUserId: 'u1', permissions: 2);

TitleRequest newRequest({
  RequestStatus status = RequestStatus.waiting,
  int askerId = 1,
  List<int> seasons = const [],
  bool is4k = false,
}) => TitleRequest(
  id: 7,
  title: (kind: seasons.isEmpty ? OutsideKind.film : OutsideKind.series, number: 11),
  status: status,
  is4k: is4k,
  askerId: askerId,
  askerName: askerId == me.id ? 'Zed' : 'Ann',
  askedAt: yesterday,
  changedAt: yesterday,
  seasons: seasons,
);

Download newDownload({double? progress = 0.4, Duration? timeLeft, int episodes = 0, bool isStuck = false}) =>
    (progress: progress, timeLeft: timeLeft, episodes: episodes, isStuck: isStuck);

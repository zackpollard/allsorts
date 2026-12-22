import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../language/language.dart';
import '../library/item_facts.dart';
import 'outside_item.dart';
import 'seerr_client.dart';
import 'standing.dart';

/// Turns what the service answers into what the app works with. A field of the wrong kind counts as missing, and an
/// entry that makes no sense is left out, so that one of them never costs the whole row.
T? _read<T extends Object>(Object? json, String field) => switch (json) {
  final Map<String, Object?> fields => switch (fields[field]) {
    final T value => value,
    _ => null,
  },
  _ => null,
};

String? _text(Object? json, String field) => switch (_read<String>(json, field)?.trim()) {
  null || '' => null,
  final text => text,
};

int? _number(Object? json, String field) => _read<num>(json, field)?.toInt();

List<Object?> _list(Object? json, String field) => _read<List<Object?>>(json, field) ?? const [];

DateTime? _time(Object? json, String field) => DateTime.tryParse(_text(json, field) ?? '');

/// It writes only the day. Jellyfin has that as midnight in UTC.
DateTime? _day(Object? json, String field) => DateTime.tryParse('${_text(json, field)}T00:00:00Z');

/// What a picture is called, wherever it comes from. Some come with a whole address.
String? _file(Object? json, String field) => _text(json, field)?.split('/').last;

SeerrFacts mapFacts(Object? json, {required Uri baseUrl}) => SeerrFacts(
  baseUrl: baseUrl,
  name: _text(json, 'applicationTitle') ?? baseUrl.host,
  hasFilms4k: _read<bool>(json, 'movie4kEnabled') ?? false,
  hasSeries4k: _read<bool>(json, 'series4kEnabled') ?? false,
  takesSingleSeasons: _read<bool>(json, 'partialRequestsEnabled') ?? true,
  hasSpecials: _read<bool>(json, 'enableSpecialEpisodes') ?? false,
  hidesThere: _read<bool>(json, 'hideAvailable') ?? false,
  hidesRequested: _read<bool>(json, 'hideRequested') ?? false,
);

/// Why nobody can sign in there with an account of a Jellyfin server.
Refusal? findObstacle(Object? json) => switch ((_read<bool>(json, 'initialized'), _number(json, 'mediaServerType'))) {
  (null, _) => Refusal.notSeerr,
  (false, _) || (_, _noServerYet) => Refusal.notSetUp,
  (_, _jellyfin) => null,
  _ => Refusal.otherKind,
};

const _jellyfin = 2;
const _noServerYet = 4;

({String code, String secret})? mapCode(Object? json) => switch ((_text(json, 'code'), _text(json, 'secret'))) {
  (final code?, final secret?) => (code: code, secret: secret),
  _ => null,
};

SeerrPerson? mapPerson(Object? json) => switch (_number(json, 'id')) {
  final id? => SeerrPerson(
    id: id,
    serverUserId: _text(json, 'jellyfinUserId'),
    permissions: _number(json, 'permissions') ?? 0,
  ),
  null => null,
};

({List<OutsideCard> cards, int pages}) mapPage(Object? json) => (
  cards: [for (final result in _list(json, 'results')) ?mapCard(result)],
  pages: switch (_number(json, 'totalPages') ?? 1) {
    > tmdbPageLimit => tmdbPageLimit,
    final pages => pages,
  },
);

List<OutsideCard> mapParts(Object? json) => [for (final part in _list(json, 'parts')) ?mapCard(part)];

/// Best known first. Where someone is themselves, such as in a talk show, is left out.
List<OutsideCard> mapCredits(Object? json) {
  final isThemselves = RegExp(r'^(self|himself|herself|themselves)\b', caseSensitive: false);
  final credits = [
    ..._list(json, 'cast').where((credit) => !isThemselves.hasMatch(_text(credit, 'character') ?? '')),
    ..._list(json, 'crew'),
  ]..sort((a, b) => (_number(b, 'voteCount') ?? 0).compareTo(_number(a, 'voteCount') ?? 0));
  final seen = <String?>{};
  return [
    for (final credit in credits)
      if (mapCard(credit) case final card? when seen.add(card.item.id)) card,
  ];
}

/// Null for people and collections.
OutsideCard? mapCard(Object? json) {
  final kind = _kindOf(_text(json, 'mediaType'));
  final number = _number(json, 'id');
  if (kind == null || number == null) {
    return null;
  }

  final title = (kind: kind, number: number);
  final media = _read<Map<String, Object?>>(json, 'mediaInfo');
  // A film and a series with the same number can be mixed up there.
  final isOther = _kindOf(_text(media, 'mediaType')) != kind;
  return (item: _mapItem(json, title), report: isOther ? const Report() : _mapCardReport(media, title));
}

/// A film that is there only in 4K is there.
Report _mapCardReport(Object? media, OutsideRef title) {
  final normal = mapReport(media, title: title, is4k: false);
  final in4k = mapReport(media, title: title, is4k: true);
  return normal.standing == Standing.free && in4k.standing == Standing.there ? in4k : normal;
}

OutsideKind? _kindOf(String? type) => switch (type) {
  'movie' => OutsideKind.film,
  'tv' => OutsideKind.series,
  _ => null,
};

BaseItemDto _mapItem(
  Object? json,
  OutsideRef title, {
  String? officialRating,
  List<BaseItemPerson>? people,
  List<MediaUrl>? trailers,
}) {
  final isFilm = title.kind == OutsideKind.film;
  final original = _text(json, isFilm ? 'originalTitle' : 'originalName');
  final released = _day(json, isFilm ? 'releaseDate' : 'firstAirDate');
  final minutes = _number(json, 'runtime') ?? 0;
  final hasVotes = (_number(json, 'voteCount') ?? 0) > 0;
  final status = isFilm ? null : _text(json, 'status');
  final isOver = const {'Ended', 'Canceled'}.contains(status);
  return BaseItemDto.of(
    id: outsideId(title.kind, title.number),
    type: isFilm ? BaseItemKind.movie : BaseItemKind.series,
    name: _text(json, isFilm ? 'title' : 'name') ?? original,
    originalTitle: original,
    overview: _text(json, 'overview'),
    taglines: [?_text(json, 'tagline')],
    genres: [for (final genre in _list(json, 'genres')) ?_text(genre, 'name')],
    studios: [
      for (final studio in _list(json, isFilm ? 'productionCompanies' : 'networks'))
        if (_text(studio, 'name') case final name?) NameGuidPair.of(name: name),
    ],
    productionYear: released?.year,
    premiereDate: released,
    endDate: isOver ? _day(json, 'lastAirDate') : null,
    // A card does not say.
    status: status == null || isOver ? status : 'Continuing',
    runTimeTicks: minutes == 0 ? null : Duration(minutes: minutes).inTicks,
    communityRating: hasVotes ? _read<num>(json, 'voteAverage')?.toDouble() : null,
    officialRating: officialRating,
    imageTags: {ImageType.primary.value: ?_file(json, 'posterPath')},
    backdropImageTags: [?_file(json, 'backdropPath')],
    people: people,
    remoteTrailers: trailers,
    providerIds: {'Tmdb': '${title.number}'},
    childCount: isFilm ? null : _countSeasons(json),
  );
}

/// Null for cards, which say nothing about seasons, and before there is one.
int? _countSeasons(Object? json) {
  final numbers = [for (final season in _list(json, 'seasons')) ?_number(season, 'seasonNumber')];
  final count = numbers.where((number) => number != specialsSeason).length;
  return count == 0 ? null : count;
}

OutsideTitle? mapTitle(Object? json, OutsideRef title, {required LanguageTag language, required bool hasSpecials}) {
  if (_number(json, 'id') == null) {
    return null;
  }

  final media = _read<Map<String, Object?>>(json, 'mediaInfo');
  final isFilm = title.kind == OutsideKind.film;
  return OutsideTitle(
    item: _mapItem(
      json,
      title,
      officialRating: _findAgeRating(json, isFilm: isFilm, country: language.country),
      people: _mapPeople(json),
      trailers: _mapTrailers(json),
    ),
    normal: mapReport(media, title: title, is4k: false),
    in4k: mapReport(media, title: title, is4k: true),
    seasons: _mapSeasons(json, hasSpecials: hasSpecials),
    collection: _number(_read<Map<String, Object?>>(json, 'collection'), 'id'),
    canBeFetched: isFilm || _number(_read<Map<String, Object?>>(json, 'externalIds'), 'tvdbId') != null,
  );
}

/// The one of [country], or else the American one, which is known for most titles.
String? _findAgeRating(Object? json, {required bool isFilm, required String? country}) {
  final ratings = _list(_read<Map<String, Object?>>(json, isFilm ? 'releases' : 'contentRatings'), 'results');
  Iterable<String> ratingsIn(String country) => ratings
      .where((rating) => _text(rating, 'iso_3166_1') == country)
      .expand(
        (rating) => isFilm
            ? _list(rating, 'release_dates').map((release) => _text(release, 'certification'))
            : [_text(rating, 'rating')],
      )
      .nonNulls;
  return [?country, 'US'].expand(ratingsIn).firstOrNull;
}

const _jobs = {'Director': PersonKind.director, 'Writer': PersonKind.writer, 'Screenplay': PersonKind.writer};

List<BaseItemPerson> _mapPeople(Object? json) {
  final credits = _read<Map<String, Object?>>(json, 'credits');
  BaseItemPerson? person(Object? json, PersonKind job, {String picture = 'profilePath'}) =>
      switch ((_number(json, 'id'), _text(json, 'name'))) {
        (final number?, final name?) => BaseItemPerson.of(
          id: outsideId(OutsideKind.person, number),
          name: name,
          type: job,
          role: _text(json, 'character'),
          primaryImageTag: _file(json, picture),
        ),
        _ => null,
      };
  return [
    ..._list(credits, 'cast').map((actor) => person(actor, PersonKind.actor)).nonNulls.take(castLimit),
    // Whoever made a series is written in another way than all the others.
    for (final creator in _list(json, 'createdBy')) ?person(creator, PersonKind.creator, picture: 'profile_path'),
    for (final member in _list(credits, 'crew'))
      if (_jobs[_text(member, 'job')] case final job?) ?person(member, job),
  ];
}

/// In the order they come in: those in the language that was asked for first, then English ones.
List<MediaUrl> _mapTrailers(Object? json) => [
  for (final video in _list(json, 'relatedVideos'))
    if ((_text(video, 'site'), _text(video, 'type'), _text(video, 'key')) case ('YouTube', 'Trailer', final key?))
      MediaUrl.of(name: _text(video, 'name'), url: '${Uri.https('www.youtube.com', 'watch', {'v': key})}'),
];

List<BaseItemDto> _mapSeasons(Object? json, {required bool hasSpecials}) {
  final seasons = [
    for (final season in _list(json, 'seasons'))
      if ((_number(season, 'seasonNumber'), _number(season, 'episodeCount')) case (
        final number?,
        final count?,
      ) when count > 0 && (hasSpecials || number != specialsSeason))
        BaseItemDto.of(
          type: BaseItemKind.season,
          indexNumber: number,
          name: _text(season, 'name'),
          childCount: count,
          premiereDate: _day(season, 'airDate'),
        ),
  ];
  bool isSpecial(BaseItemDto season) => season.indexNumber == specialsSeason;
  return [...seasons.where((season) => !isSpecial(season)), ...seasons.where(isSpecial)];
}

/// Someone from a cast, filled the way Jellyfin fills its own people.
BaseItemDto? mapCastMember(Object? json) => switch (_number(json, 'id')) {
  final number? => BaseItemDto.of(
    id: outsideId(OutsideKind.person, number),
    type: BaseItemKind.person,
    name: _text(json, 'name'),
    overview: _text(json, 'biography'),
    premiereDate: _day(json, 'birthday'),
    endDate: _day(json, 'deathday'),
    productionLocations: [?_text(json, 'placeOfBirth')],
    imageTags: {ImageType.primary.value: ?_file(json, 'profilePath')},
    providerIds: {'Tmdb': '$number'},
  ),
  null => null,
};

List<BaseItemDto> mapGenres(Object? json, OutsideKind kind) => [
  if (json is List<Object?>)
    for (final genre in json)
      if ((_number(genre, 'id'), _text(genre, 'name')) case (final number?, final name?))
        BaseItemDto.of(id: outsideId(kind, number), type: BaseItemKind.genre, name: name),
];

/// How its owner arranged the rows, without those that are switched off.
Iterable<({int id, int type, String? title, String? data})> mapRows(Object? json) => [
  if (json is List<Object?>)
    for (final row in json)
      if ((_number(row, 'id'), _number(row, 'type')) case (
        final id?,
        final type?,
      ) when _read<bool>(row, 'enabled') ?? false)
        (id: id, type: type, title: _text(row, 'title'), data: _text(row, 'data')),
];

/// The numbers it writes for the state of a title, or of a season.
abstract final class _Media {
  static const waiting = 2;
  static const approved = 3;
  static const partlyThere = 4;
  static const there = 5;
  static const blocked = 6;
}

const _requestStatuses = {
  1: RequestStatus.waiting,
  2: RequestStatus.approved,
  3: RequestStatus.declined,
  4: RequestStatus.failed,
  5: RequestStatus.finished,
};

/// What a request makes of a title, from what says most.
const _telling = [Standing.loading, Standing.waiting, Standing.approved, Standing.failed];

/// How it stands with a title in one quality. The requests come before the number of the title, which can stay as it was
/// after one was taken back.
Report mapReport(Object? media, {required OutsideRef title, required bool is4k}) {
  final suffix = is4k ? '4k' : '';
  final files = _list(media, 'downloadStatus$suffix');
  final download = _mapDownload(files);
  final requests = _mapRequests(media, title: title, is4k: is4k);
  final number = _number(media, 'status$suffix');
  final asked = [for (final request in requests) ?_standingOf(request.status, isLoading: download != null)];
  return Report(
    standing: switch (number) {
      _Media.there => Standing.there,
      _ when _number(media, 'status') == _Media.blocked => Standing.blocked,
      _Media.partlyThere => Standing.partlyThere,
      _ when asked.isNotEmpty => title.kind == OutsideKind.film ? asked.first : _telling.firstWhere(asked.contains),
      _Media.approved => download == null ? Standing.approved : Standing.loading,
      _Media.waiting => Standing.waiting,
      _ when requests.firstOrNull?.status == RequestStatus.declined => Standing.declined,
      _ => Standing.free,
    },
    download: download,
    requests: requests,
    seasons: _mapSeasonStandings(media, files: files, is4k: is4k),
    isNamed: _text(media, 'jellyfinMediaId$suffix') != null,
  );
}

/// Null for a request that changes nothing any more.
Standing? _standingOf(RequestStatus? status, {required bool isLoading}) => switch (status) {
  RequestStatus.waiting => Standing.waiting,
  RequestStatus.approved => isLoading ? Standing.loading : Standing.approved,
  RequestStatus.failed => Standing.failed,
  RequestStatus.declined || RequestStatus.finished || null => null,
};

/// A season that was asked for is only in the requests, and the list of seasons can be behind on one that was approved.
Map<int, Standing> _mapSeasonStandings(Object? media, {required List<Object?> files, required bool is4k}) {
  final loading = {for (final file in files) ?_number(_read<Map<String, Object?>>(file, 'episode'), 'seasonNumber')};
  final asked = <int, Set<Standing>>{};
  for (final request in _list(media, 'requests').where((request) => _isIn4k(request) == is4k)) {
    final status = _requestStatuses[_number(request, 'status')];
    for (final season in _list(request, 'seasons')) {
      final number = _number(season, 'seasonNumber');
      final hasArrived = _requestStatuses[_number(season, 'status')] == RequestStatus.finished;
      final standing = _standingOf(status, isLoading: loading.contains(number));
      if (number != null && standing != null) {
        (asked[number] ??= {}).add(hasArrived ? Standing.there : standing);
      }
    }
  }
  final known = {
    for (final season in _list(media, 'seasons'))
      ?_number(season, 'seasonNumber'): _number(season, is4k ? 'status4k' : 'status'),
  };
  return {
    for (final number in {...known.keys, ...asked.keys})
      number: ?switch (known[number]) {
        _Media.there => Standing.there,
        _Media.partlyThere => Standing.partlyThere,
        final status =>
          [Standing.there, ..._telling].where((asked[number] ?? const {}).contains).firstOrNull ??
              (status == _Media.approved ? Standing.approved : null),
      },
  };
}

bool _isIn4k(Object? request) => _read<bool>(request, 'is4k') ?? false;

List<TitleRequest> _mapRequests(Object? media, {required OutsideRef title, required bool is4k}) =>
    [
      for (final json in _list(media, 'requests'))
        if (mapRequest(json, title: title) case final request? when request.is4k == is4k) request,
    ]..sort((a, b) {
      final byTime = b.askedAt.compareTo(a.askedAt);
      return byTime == 0 ? b.id.compareTo(a.id) : byTime;
    });

/// [title] is what it is about, where the request itself does not say so.
TitleRequest? mapRequest(Object? json, {OutsideRef? title}) {
  final media = _read<Map<String, Object?>>(json, 'media');
  final (kind, number) = (_kindOf(_text(json, 'type')), _number(media, 'tmdbId'));
  final about = title ?? (kind == null || number == null ? null : (kind: kind, number: number));
  final asker = _read<Map<String, Object?>>(json, 'requestedBy');
  final (id, status) = (_number(json, 'id'), _requestStatuses[_number(json, 'status')]);
  final askedAt = _time(json, 'createdAt');
  if (id == null || status == null || about == null || askedAt == null) {
    return null;
  }

  return TitleRequest(
    id: id,
    title: about,
    status: status,
    is4k: _isIn4k(json),
    askerId: _number(asker, 'id') ?? 0,
    askerName: _text(asker, 'displayName') ?? '',
    askedAt: askedAt,
    changedAt: _time(json, 'updatedAt') ?? askedAt,
    seasons: [for (final season in _list(json, 'seasons')) ?_number(season, 'seasonNumber')]..sort(),
  );
}

({List<RequestEntry> entries, int total}) mapEntries(Object? json) {
  final entries = [for (final entry in _list(json, 'results')) ?_mapEntry(entry)];
  return (entries: entries, total: _number(_read<Map<String, Object?>>(json, 'pageInfo'), 'results') ?? entries.length);
}

/// What it says about the title leaves the requests out, of which this is one.
RequestEntry? _mapEntry(Object? json) {
  final request = mapRequest(json);
  final media = _read<Map<String, Object?>>(json, 'media');
  return request == null
      ? null
      : (
          request: request,
          report: mapReport(
            {
              ...?media,
              'requests': [json],
            },
            title: request.title,
            is4k: request.is4k,
          ),
        );
}

/// How many wait, of everybody.
int mapWaitingCount(Object? json) => _number(json, 'pending') ?? 0;

({Allowance films, Allowance seasons}) mapAllowances(Object? json) {
  Allowance allowance(String kind) {
    final quota = _read<Map<String, Object?>>(json, kind);
    final limit = _number(quota, 'limit') ?? 0;
    return Allowance(limit: limit == 0 ? null : limit, used: _number(quota, 'used') ?? 0, days: _number(quota, 'days'));
  }

  return (films: allowance('movie'), seasons: allowance('tv'));
}

const _moving = {'downloading', 'queued', 'completed'};

/// Null when nothing is being downloaded. A whole season is there once for each of its episodes, each time with its
/// full size.
Download? _mapDownload(List<Object?> files) {
  if (files.isEmpty) {
    return null;
  }

  final downloads = {for (final (index, file) in files.indexed) _text(file, 'downloadId') ?? index: file}.values;
  int sum(String field) => downloads.fold(0, (sum, file) => sum + (_number(file, field) ?? 0));
  final (size, left) = (sum('size'), sum('sizeLeft'));
  final times = [for (final file in downloads) ?_mapTimeLeft(_text(file, 'timeLeft'))]..sort();
  return (
    progress: size == 0 ? null : (1 - left / size).clamp(0, 1),
    timeLeft: times.lastOrNull,
    episodes: files.where((file) => _read<Map<String, Object?>>(file, 'episode') != null).length,
    isStuck: !downloads.any((file) => _moving.contains(_text(file, 'status')?.toLowerCase())),
  );
}

/// From `00:12:00`, or `1.02:12:00` with days.
Duration? _mapTimeLeft(String? text) {
  final match = RegExp(r'^(?:(\d+)\.)?(\d+):(\d+):(\d+)').firstMatch(text ?? '');
  if (match == null) {
    return null;
  }

  final [days, hours, minutes, seconds] = [for (var group = 1; group <= 4; group++) int.parse(match[group] ?? '0')];
  return Duration(days: days, hours: hours, minutes: minutes, seconds: seconds);
}

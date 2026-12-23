import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../accounts/server_connector.dart';
import '../constants.dart';
import '../language/language.dart';
import '../library/shelf.dart';
import 'outside_item.dart';
import 'seerr_answers.dart';
import 'standing.dart';

/// Every no, from looking for the service to asking for a title.
enum Refusal {
  // Looking for it. Those that say more come later.
  invalidAddress,
  unreachable,
  notSeerr,
  notTrusted,
  clockUnset,
  otherKind,
  notSetUp,

  // Signing in. The first two leave the password.
  quickConnectOff,
  quickConnectUnknown,
  otherServer,
  noJellyfin,
  noAccount,
  wrongPassword,
  signInOff,
  signInFailed,
  needsRestart,

  // Asking and deciding.
  signedOut,
  notAllowed,

  /// Signed out or not allowed: the service says the same for both.
  unclear,
  limitUsed,
  blocked,
  taken,
  nothingLeft,
  tooLate,
  decided,
  gone,
  noDetails,
  silent,
}

class SeerrRefused implements Exception {
  const SeerrRefused(this.reason);

  final Refusal reason;

  @override
  String toString() => 'Refused: ${reason.name}';
}

/// The service for requests cannot be reached, or something in front of it answers instead. That says nothing about the
/// server.
class SeerrUnreachable extends ServerUnreachable {
  const SeerrUnreachable(super.reason);
}

/// What the service says about itself to anyone.
class SeerrFacts {
  const SeerrFacts({
    required this.baseUrl,
    required this.name,
    this.hasFilms4k = false,
    this.hasSeries4k = false,
    this.takesSingleSeasons = true,
    this.hasSpecials = false,
    this.hidesThere = false,
    this.hidesRequested = false,
  });

  final Uri baseUrl;

  /// As its owner called it.
  final String name;
  final bool hasFilms4k;
  final bool hasSeries4k;
  final bool takesSingleSeasons;
  final bool hasSpecials;

  /// What the rows should leave out.
  final bool hidesThere;
  final bool hidesRequested;
}

/// Its rights, by their bits. Whoever has [admin] has all of them.
abstract final class _Right {
  static const admin = 2;
  static const manageRequests = 16;
  static const request = 32;
  static const approve = 128;
  static const approveFilms = 256;
  static const approveSeries = 512;
  static const request4k = 1024;
  static const requestFilms4k = 2048;
  static const requestSeries4k = 4096;
  static const viewRequests = 16384;
  static const approve4k = 32768;
  static const approveFilms4k = 65536;
  static const approveSeries4k = 131072;
  static const requestFilms = 262144;
  static const requestSeries = 524288;
}

/// Someone there, and what they may do.
class SeerrPerson {
  const SeerrPerson({required this.id, required this.serverUserId, required this.permissions});

  final int id;

  /// Who they are on the Jellyfin server.
  final String? serverUserId;
  final int permissions;

  bool canAsk(OutsideKind kind, {bool is4k = false}) => switch (kind) {
    OutsideKind.film when is4k => _has(_Right.request4k | _Right.requestFilms4k),
    OutsideKind.film => _has(_Right.request | _Right.requestFilms),
    OutsideKind.series when is4k => _has(_Right.request4k | _Right.requestSeries4k),
    OutsideKind.series => _has(_Right.request | _Right.requestSeries),
    _ => false,
  };

  bool isApprovedAtOnce(OutsideKind kind, {bool is4k = false}) {
    final isFilm = kind == OutsideKind.film;
    final byKind = switch (is4k) {
      true => _Right.approve4k | (isFilm ? _Right.approveFilms4k : _Right.approveSeries4k),
      false => _Right.approve | (isFilm ? _Right.approveFilms : _Right.approveSeries),
    };
    return _has(_Right.manageRequests | byKind);
  }

  bool get canDecide => _has(_Right.manageRequests);

  bool get canSeeOthers => _has(_Right.manageRequests | _Right.viewRequests);

  /// Whether they have one of these [rights].
  bool _has(int rights) => permissions & (rights | _Right.admin) != 0;
}

/// A list of titles there, which comes in pages.
class SeerrList {
  const SeerrList._(this._path, [this._parameters = const {}]);

  SeerrList.search(String term) : this._('/search', {'query': term});

  /// Everything of a genre, studio or network.
  factory SeerrList.about(OutsideRef subject) => SeerrList._(switch (subject) {
    (kind: OutsideKind.filmGenre, :final number) => '$_films/genre/$number',
    (kind: OutsideKind.seriesGenre, :final number) => '$_series/genre/$number',
    (kind: OutsideKind.studio, :final number) => '$_films/studio/$number',
    (kind: OutsideKind.network, :final number) => '$_series/network/$number',
    _ => throw ArgumentError.value(subject, 'subject', 'Has no list'),
  });

  /// What its own page calls similar is any title at all, so this asks for what is recommended.
  factory SeerrList.similarTo(OutsideRef title) => SeerrList._('${_pathOf(title)}/recommendations');

  static const _films = '/discover/movies';
  static const _series = '/discover/tv';

  static const trending = SeerrList._('/discover/trending');
  static const popularFilms = SeerrList._(_films);
  static const popularSeries = SeerrList._(_series);
  static const upcomingFilms = SeerrList._('$_films/upcoming');
  static const upcomingSeries = SeerrList._('$_series/upcoming');

  final String _path;
  final Map<String, String> _parameters;

  /// For these two lists, the language is the one a title was made in.
  bool get _takesLanguage => _path != _films && _path != _series;
}

/// A row someone set up there. Only rows of titles have a [list].
typedef DiscoverRow = ({int id, ShelfKind kind, String? name, SeerrList? list});

/// Where the pictures of titles outside come from: the service itself, the part of it that shrinks pictures for its web
/// page, or the internet.
enum PictureWay { service, page, internet }

String _pathOf(OutsideRef title) => switch (title.kind) {
  OutsideKind.film => '/movie/${title.number}',
  OutsideKind.series => '/tv/${title.number}',
  OutsideKind.person => '/person/${title.number}',
  _ => throw ArgumentError.value(title, 'title', 'Has no page'),
};

/// The service on someone's server that gets what is missing. Nothing else knows its addresses, numbers and words.
/// Throws [SeerrRefused], [SeerrUnreachable], [CertificateNotTrusted] or [RequestRejected].
///
/// What it throws names no address and nothing anybody searched for, because that ends up in reports.
class SeerrClient {
  SeerrClient({required ApiTransport transport, required this.baseUrl, this.cookie, this.onCookie})
    : _transport = transport;

  static const _factsPath = '/settings/public';

  final ApiTransport _transport;
  final Uri baseUrl;

  /// The session, written the way it came.
  String? cookie;

  /// Told about every new one.
  final void Function(String cookie)? onCookie;

  /// Two halves that belong together, for a service that wants proof that a change comes from its own page.
  ({String cookie, String header})? _proof;

  Future<SeerrFacts> getFacts() async {
    final ApiResponse response;
    try {
      response = await _send('GET', _factsPath);
    } on FormatException {
      throw const SeerrRefused(Refusal.notSeerr);
    }

    final ApiResponse(:statusCode, :body) = response;
    if (statusCode > _lastAnswer) {
      throw SeerrUnreachable('$statusCode for $_factsPath');
    }

    if (findObstacle(body) case final obstacle?) {
      throw SeerrRefused(obstacle);
    }

    return mapFacts(body, baseUrl: landedAt(baseUrl, response, '$_root$_factsPath'));
  }

  /// Signs in with a code that [approve] confirms on the Jellyfin server.
  Future<void> signInByCode(Future<bool> Function(String code) approve) async {
    const path = '/auth/jellyfin/quickconnect';
    final started = await _ask(
      'POST',
      '$path/initiate',
      refusals: const {404: Refusal.quickConnectUnknown, 500: Refusal.noJellyfin},
    );
    final (:code, :secret) = mapCode(started) ?? (throw const SeerrRefused(Refusal.signInFailed));
    if (!await approve(code)) {
      throw const SeerrRefused(Refusal.otherServer);
    }

    await _signIn(
      '$path/authenticate',
      {'secret': secret},
      const {403: Refusal.noAccount, 404: Refusal.otherServer, 500: Refusal.signInFailed},
    );
  }

  /// Without an e-mail, it cannot add more than one person.
  Future<void> signInByPassword({required String name, required String password}) => _signIn(
    '/auth/jellyfin',
    {'username': name, 'password': password, 'email': name},
    const {
      401: Refusal.wrongPassword,
      403: Refusal.noAccount,
      404: Refusal.noJellyfin,
      502: Refusal.noJellyfin,
      500: Refusal.signInFailed,
    },
  );

  /// When its database is broken, it says that all is well and gives nothing to sign in with.
  Future<void> _signIn(String path, Map<String, String> body, Map<int, Refusal> refusals) async {
    cookie = null;
    await _ask('POST', path, body: body, refusals: refusals);
    if (cookie == null) {
      throw const SeerrRefused(Refusal.needsRestart);
    }
  }

  Future<SeerrPerson> getMe() async => mapPerson(await _ask('GET', '/auth/me')) ?? (throw _nonsense('/auth/me'));

  Future<void> signOut() => _ask('POST', '/auth/logout');

  Future<({List<OutsideCard> cards, int pages})> getCards(
    SeerrList list, {
    required int page,
    required LanguageTag language,
  }) async => mapPage(
    await _ask(
      'GET',
      list._path,
      query: {...list._parameters, 'page': '$page', if (list._takesLanguage) 'language': _codeOf(language)},
      refusals: _noDetails,
      timeout: list._path == '/search' ? seerrSearchTimeout : seerrTimeout,
    ),
  );

  /// Without the kinds this version does not know, and those that only repeat what is in the library.
  Future<List<DiscoverRow>> getRows() async => [
    for (final row in mapRows(await _ask('GET', '/settings/discover')))
      if (_rowOf(row.type, row.data ?? '') case (final kind, final list))
        (id: row.id, kind: kind, name: row.title, list: list),
  ];

  static (ShelfKind, SeerrList?)? _rowOf(int type, String data) => switch (type) {
    4 => const (ShelfKind.trending, SeerrList.trending),
    5 => const (ShelfKind.popularFilms, SeerrList.popularFilms),
    6 => const (ShelfKind.filmGenres, null),
    7 => const (ShelfKind.upcomingFilms, SeerrList.upcomingFilms),
    8 => const (ShelfKind.studios, null),
    9 => const (ShelfKind.popularSeries, SeerrList.popularSeries),
    10 => const (ShelfKind.seriesGenres, null),
    11 => const (ShelfKind.upcomingSeries, SeerrList.upcomingSeries),
    12 => const (ShelfKind.networks, null),
    _ when data.isEmpty => null,
    13 => (ShelfKind.outsideRow, SeerrList._(SeerrList._films, {'keywords': data})),
    14 => (ShelfKind.outsideRow, SeerrList._(SeerrList._films, {'genre': data})),
    15 => (ShelfKind.outsideRow, SeerrList._(SeerrList._series, {'keywords': data})),
    16 => (ShelfKind.outsideRow, SeerrList._(SeerrList._series, {'genre': data})),
    17 => (ShelfKind.outsideRow, SeerrList.search(data)),
    18 => (ShelfKind.outsideRow, SeerrList._('${SeerrList._films}/studio/${Uri.encodeComponent(data)}')),
    19 => (ShelfKind.outsideRow, SeerrList._('${SeerrList._series}/network/${Uri.encodeComponent(data)}')),
    20 => (ShelfKind.outsideRow, SeerrList._(SeerrList._films, _streamedBy(data))),
    21 => (ShelfKind.outsideRow, SeerrList._(SeerrList._series, _streamedBy(data))),
    _ => null,
  };

  /// From a country and the services there, such as `GB,8|337`.
  static Map<String, String> _streamedBy(String data) {
    final [country, ...services] = data.split(',');
    return {'watchRegion': country, 'watchProviders': services.join(',')};
  }

  /// The genres of a kind, or the well-known studios or networks, which are a fixed list.
  Future<List<BaseItemDto>> getSubjects(OutsideKind kind, {required LanguageTag language}) async => switch (kind) {
    OutsideKind.filmGenre || OutsideKind.seriesGenre => mapGenres(
      await _ask(
        'GET',
        kind == OutsideKind.filmGenre ? '/genres/movie' : '/genres/tv',
        query: {'language': _codeOf(language)},
        refusals: _noDetails,
      ),
      kind,
    ),
    OutsideKind.studio => _listed(_studios, kind),
    OutsideKind.network => _listed(_networks, kind),
    _ => throw ArgumentError.value(kind, 'kind', 'Has no list'),
  };

  static List<BaseItemDto> _listed(Map<String, int> names, OutsideKind kind) => [
    for (final MapEntry(:key, :value) in names.entries)
      BaseItemDto.of(id: outsideId(kind, value), type: BaseItemKind.studio, name: key),
  ];

  /// Seasons of specials are left out where it does not take them.
  Future<OutsideTitle> getTitle(OutsideRef title, {required LanguageTag language, bool hasSpecials = false}) async {
    final path = _pathOf(title);
    final answer = await _ask(
      'GET',
      path,
      query: {'language': _codeOf(language)},
      refusals: _noDetails,
      // One with hundreds of episodes takes it long.
      timeout: title.kind == OutsideKind.series ? seerrSlowTimeout : seerrTimeout,
    );
    return mapTitle(answer, title, language: language, hasSpecials: hasSpecials) ?? (throw _nonsense(path));
  }

  Future<List<OutsideCard>> getCollection(int number, {required LanguageTag language}) async =>
      mapParts(await _ask('GET', '/collection/$number', query: {'language': _codeOf(language)}, refusals: _noDetails));

  Future<BaseItemDto> getPerson(int number, {required LanguageTag language}) async {
    final path = _pathOf((kind: OutsideKind.person, number: number));
    final answer = await _ask('GET', path, query: {'language': _codeOf(language)}, refusals: _noDetails);
    return mapCastMember(answer) ?? (throw _nonsense(path));
  }

  /// What someone is known for, best known first.
  Future<List<OutsideCard>> getCredits(int number, {required LanguageTag language}) async => mapCredits(
    await _ask('GET', '/person/$number/combined_credits', query: {'language': _codeOf(language)}, refusals: _noDetails),
  );

  /// Newest first. Without a [personId] of everybody, which can take long, because it first asks everything that
  /// downloads for it.
  Future<({List<RequestEntry> entries, int total})> getRequests({
    int? personId,
    bool isWaitingOnly = false,
    required int start,
    required int limit,
  }) async => mapEntries(
    await _ask(
      'GET',
      personId == null ? '/request' : '/user/$personId/requests',
      query: {
        'take': '$limit',
        'skip': '$start',
        if (personId == null) ...{'filter': isWaitingOnly ? 'pending' : 'all', 'sort': 'added'},
      },
      timeout: personId == null ? seerrSlowTimeout : seerrTimeout,
    ),
  );

  Future<int> countWaiting() async => mapWaitingCount(await _ask('GET', '/request/count'));

  Future<({Allowance films, Allowance seasons})> getAllowances(int personId) async =>
      mapAllowances(await _ask('GET', '/user/$personId/quota'));

  /// [seasons] is empty for a film.
  Future<TitleRequest> ask(OutsideRef title, {required bool is4k, List<int> seasons = const []}) async {
    final isFilm = title.kind == OutsideKind.film;
    final answer = await _act(
      'POST',
      '/request',
      body: {
        'mediaType': isFilm ? 'movie' : 'tv',
        'mediaId': title.number,
        'is4k': is4k,
        if (!isFilm) 'seasons': seasons,
      },
      refusals: const {202: Refusal.nothingLeft, 409: Refusal.taken, 500: Refusal.noDetails},
    );
    // One that cannot be passed on is thrown away at once, and what is left of it has no number.
    return mapRequest(answer, title: title) ?? (throw const SeerrRefused(Refusal.noDetails));
  }

  /// Puts [seasons] in the place of those that were asked for.
  Future<void> changeSeasons(TitleRequest request, List<int> seasons) => _act(
    'PUT',
    '/request/${request.id}',
    body: {'mediaType': 'tv', 'seasons': seasons},
    refusals: const {202: Refusal.nothingLeft, ..._overtaken},
  );

  Future<void> withdraw(int requestId) =>
      _act('DELETE', '/request/$requestId', refusals: const {401: Refusal.tooLate, ..._overtaken});

  Future<void> decide(int requestId, {required bool isApproved}) =>
      _act('POST', '/request/$requestId/${isApproved ? 'approve' : 'decline'}', refusals: _overtaken);

  Future<void> retry(int requestId) => _act('POST', '/request/$requestId/retry', refusals: _overtaken);

  static const _overtaken = {404: Refusal.gone, 409: Refusal.decided};

  /// It answers the same for a title that does not exist and when it cannot look one up.
  static const _noDetails = {500: Refusal.noDetails};

  /// The first way a small picture comes. That it hands them on is a setting which few people switch on. A proxy may
  /// have a page to sign in at instead.
  Future<PictureWay> findPictureWay() async {
    final files = await _ask('GET', '/backdrops', refusals: _noDetails);
    final file = files is List<Object?> ? files.whereType<String>().firstOrNull?.split('/').last : null;
    if (file == null) {
      throw const SeerrRefused(Refusal.noDetails);
    }

    for (final way in const [PictureWay.service, PictureWay.page]) {
      final request = ApiRequest(
        method: 'GET',
        uri: pictureUri(file, width: 0, way: way),
        headers: const {},
      );
      final response = await _carry(request, path: 'a picture', timeout: seerrTimeout);
      if (response.statusCode == 200 && (response.mimeType?.startsWith('image/') ?? false)) {
        return way;
      }
    }
    return PictureWay.internet;
  }

  /// The first that is not smaller than [width]. Each has a size of its own on the way through the web page.
  Uri pictureUri(String file, {required int width, required PictureWay way}) {
    final (size, scaled) = _pictureSizes.firstWhere((size) => size.$1 >= width, orElse: () => _pictureSizes.last);
    final original = 't/p/w$size/${Uri.encodeComponent(file)}';
    const internet = 'https://image.tmdb.org';
    return Uri.parse(switch (way) {
      PictureWay.service => '$baseUrl/imageproxy/tmdb/$original',
      PictureWay.page => '$baseUrl/_next/image?url=${_encode('$internet/$original')}&w=$scaled&q=75',
      PictureWay.internet => '$internet/$original',
    });
  }

  static const _pictureSizes = [(185, 256), (342, 384), (500, 640), (780, 828), (1280, 1920)];

  static const _root = '/api/v1';
  static const _sessionCookie = 'connect.sid';
  static const _proofCookie = '_csrf';
  static const _proofHeaderCookie = 'XSRF-TOKEN';

  /// What it says itself. Anything above comes from what stands in for it while it is away.
  static const _lastAnswer = 501;

  /// With a country, the texts would be missing that were only written for another one. These two are written in ways
  /// that depend on it.
  static String _codeOf(LanguageTag language) => switch (language) {
    LanguageTag(language: 'pt' || 'zh', :final country?) => '${language.language}-$country',
    _ => language.language,
  };

  /// Stricter than [Uri] does it by itself: a space as `+` and most signs are refused.
  static String _encode(String value) =>
      Uri.encodeQueryComponent(value).replaceAllMapped(RegExp('[+*]'), (match) => match[0] == '+' ? '%20' : '%2A');

  Future<Object?> _act(String method, String path, {Object? body, required Map<int, Refusal> refusals}) =>
      _ask(method, path, body: body, refusals: refusals, timeout: seerrActTimeout);

  /// Returns what it answered. [refusals] says what each status means here, unless its words say more.
  Future<Object?> _ask(
    String method,
    String path, {
    Map<String, String> query = const {},
    Object? body,
    Map<int, Refusal> refusals = const {},
    Duration timeout = seerrTimeout,
  }) async {
    ApiResponse response;
    try {
      response = await _send(method, path, query: query, body: body, timeout: timeout);
      if (response.statusCode == 403 && _messageOf(response.body) == 'invalid csrf token') {
        await _send('GET', _factsPath);
        response = await _send(method, path, query: query, body: body, timeout: timeout);
      }
    } on FormatException {
      throw _nonsense(path);
    }

    final ApiResponse(:statusCode, body: answer) = response;
    final refusal = _explain(answer, statusCode) ?? refusals[statusCode];
    if (refusal != null) {
      throw SeerrRefused(refusal);
    }

    // It always answers in JSON. Something in front of it, such as a page to sign in at, does not.
    if (statusCode > _lastAnswer || (answer == null && statusCode != 204)) {
      throw SeerrUnreachable('$statusCode for $path');
    }

    return statusCode < 300 ? answer : throw RequestRejected(statusCode, path);
  }

  static SeerrUnreachable _nonsense(String path) => SeerrUnreachable('Something else answers for $path');

  static String? _messageOf(Object? answer) => switch (answer) {
    {'message': final String message} => message,
    _ => null,
  };

  /// What its own words say, where the status alone could mean several things.
  static Refusal? _explain(Object? answer, int status) => switch ((status, answer)) {
    (401, {'message': "cookie '$_sessionCookie' required"}) => Refusal.unclear,
    (403, {'error': _}) => Refusal.unclear,
    (403, {'message': final String message}) => switch (message) {
      _ when message.endsWith('Quota exceeded.') => Refusal.limitUsed,
      _ when message.endsWith('blocklisted.') || message.endsWith('blacklisted.') => Refusal.blocked,
      _ when message.startsWith('You do not have permission') => Refusal.notAllowed,
      _ => null,
    },
    (500, {'error': 'Jellyfin login is disabled'}) => Refusal.signInOff,
    _ => null,
  };

  Future<ApiResponse> _send(
    String method,
    String path, {
    Map<String, String> query = const {},
    Object? body,
    Duration timeout = seerrTimeout,
  }) async {
    final parameters = query.entries.map((entry) => '${entry.key}=${_encode(entry.value)}').join('&');
    final proof = method == 'GET' ? null : _proof;
    final cookies = [
      if (cookie case final cookie?) '$_sessionCookie=$cookie',
      if (proof != null) '$_proofCookie=${proof.cookie}',
    ];
    final response = await _carry(
      ApiRequest(
        method: method,
        uri: Uri.parse('$baseUrl$_root$path${parameters.isEmpty ? '' : '?$parameters'}'),
        headers: {if (cookies.isNotEmpty) 'Cookie': cookies.join('; '), 'X-XSRF-TOKEN': ?proof?.header},
        body: body,
      ),
      path: path,
      timeout: timeout,
    );
    _keepCookies(response.cookies);
    return response;
  }

  void _keepCookies(Map<String, String> cookies) {
    if (cookies case {_proofCookie: final cookie, _proofHeaderCookie: final header}) {
      _proof = (cookie: cookie, header: header);
    }
    if (cookies[_sessionCookie] case final next? when next.isNotEmpty && next != cookie) {
      cookie = next;
      onCookie?.call(next);
    }
  }

  /// What went wrong on the way may name the whole address, with what someone searched for.
  Future<ApiResponse> _carry(ApiRequest request, {required String path, required Duration timeout}) async {
    try {
      return await _transport.send(request).timeout(timeout);
    } on CertificateNotTrusted {
      rethrow;
    } on ServerUnreachable {
      throw SeerrUnreachable('No answer for $path');
    } on TimeoutException {
      throw SeerrUnreachable('No answer in time for $path');
    }
  }
}

/// Those its web page offers. It has no list of them itself.
const _studios = {
  'Disney': 2,
  '20th Century Studios': 127928,
  'Sony Pictures': 34,
  'Warner Bros. Pictures': 174,
  'Universal': 33,
  'Paramount': 4,
  'Pixar': 3,
  'DreamWorks': 521,
  'Marvel Studios': 420,
  'DC': 9993,
  'A24': 41077,
};
const _networks = {
  'Netflix': 213,
  'Disney+': 2739,
  'Prime Video': 1024,
  'Apple TV+': 2552,
  'Hulu': 453,
  'HBO': 49,
  'Discovery+': 4353,
  'ABC': 2,
  'FOX': 19,
  'Cinemax': 359,
  'AMC': 174,
  'Showtime': 67,
  'Starz': 318,
  'The CW': 71,
  'NBC': 6,
  'CBS': 16,
  'Paramount+': 4330,
  'BBC One': 4,
  'Cartoon Network': 56,
  'Adult Swim': 80,
  'Nickelodeon': 13,
  'Peacock': 3353,
};

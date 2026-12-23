import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'seerr_recordings.dart';

const _english = LanguageTag(language: 'en', country: 'GB');

Matcher refuses(Refusal reason) => throwsA(isA<SeerrRefused>().having((error) => error.reason, 'reason', reason));

ApiResponse withSession(Object? body, {String session = 's%3Aone.a'}) =>
    ApiResponse(200, body, null, {'connect.sid': session});

void main() {
  const film = (kind: OutsideKind.film, number: 603);
  const series = (kind: OutsideKind.series, number: 1396);
  final seerr = Uri.parse('http://seerr:5055');

  ({FakeServer server, SeerrClient sut, List<String> cookies}) newClient(
    Map<String, Object?> answers, {
    String? cookie = 's%3Aold.a',
    String? address,
  }) {
    final server = FakeServer({
      for (final MapEntry(:key, :value) in answers.entries) key.replaceFirst(' ', ' /api/v1'): value,
    });
    final cookies = <String>[];
    final sut = SeerrClient(
      transport: server,
      baseUrl: address == null ? seerr : Uri.parse(address),
      cookie: cookie,
      onCookie: cookies.add,
    );
    return (server: server, sut: sut, cookies: cookies);
  }

  group('what is asked for', () {
    for (final (term, encoded) in [
      ("what's up", 'what%27s%20up'),
      ('amélie', 'am%C3%A9lie'),
      ('100% (a+b)', '100%25%20%28a%2Bb%29'),
      ('a*b & c', 'a%2Ab%20%26%20c'),
    ]) {
      test('is written the way it takes it: $term', () async {
        final (:server, :sut, cookies: _) = newClient({'GET /search': recorded('search-mixed')});

        await sut.getCards(SeerrList.search(term), page: 1, language: _english);

        expect(server.requests.single.uri.query, 'query=$encoded&page=1&language=en');
      });
    }

    for (final (tag, code) in [
      (_english, 'en'),
      (const LanguageTag(language: 'pt', country: 'BR'), 'pt-BR'),
      (const LanguageTag(language: 'zh', country: 'TW'), 'zh-TW'),
      (const LanguageTag(language: 'pt'), 'pt'),
    ]) {
      test('is in the language $code', () async {
        final (:server, :sut, cookies: _) = newClient({'GET /movie/603': recorded('film-missing')});

        await sut.getTitle(film, language: tag);

        expect(server.requests.single.uri.queryParameters, {'language': code});
      });
    }

    for (final (list, path, hasLanguage) in [
      (SeerrList.trending, '/discover/trending', true),
      (SeerrList.popularFilms, '/discover/movies', false),
      (SeerrList.popularSeries, '/discover/tv', false),
      (SeerrList.upcomingFilms, '/discover/movies/upcoming', true),
      (SeerrList.upcomingSeries, '/discover/tv/upcoming', true),
      (SeerrList.about((kind: OutsideKind.filmGenre, number: 28)), '/discover/movies/genre/28', true),
      (SeerrList.about((kind: OutsideKind.seriesGenre, number: 18)), '/discover/tv/genre/18', true),
      (SeerrList.about((kind: OutsideKind.studio, number: 2)), '/discover/movies/studio/2', true),
      (SeerrList.about((kind: OutsideKind.network, number: 213)), '/discover/tv/network/213', true),
      (SeerrList.similarTo(film), '/movie/603/recommendations', true),
      (SeerrList.similarTo(series), '/tv/1396/recommendations', true),
    ]) {
      test('of $path ${hasLanguage ? 'names' : 'does not name'} the language', () async {
        final (:server, :sut, cookies: _) = newClient({'GET $path': recorded('trending')});

        final page = await sut.getCards(list, page: 2, language: _english);

        expect(page.cards, isNotEmpty);
        expect(server.requests.single.uri.queryParameters, {'page': '2', if (hasLanguage) 'language': 'en'});
      });
    }

    test('carries the session as it was written', () async {
      final (:server, :sut, cookies: _) = newClient({'GET /auth/me': recorded('auth-me-asker')});

      final me = await sut.getMe();

      expect(me.serverUserId, isNotNull);
      expect(server.requests.single.headers['Cookie'], 'connect.sid=s%3Aold.a');
    });

    test('goes below the address, wherever that is', () async {
      final (:server, :sut, cookies: _) = newClient(const {}, address: 'https://home/requests');
      server.answers['GET /requests/api/v1/auth/me'] = recorded('auth-me-asker');

      expect((await sut.getMe()).id, 2);
    });
  });

  group('getFacts', () {
    for (final name in ['settings-public', 'settings-public-2.7.3']) {
      test('knows $name', () async {
        final (server: _, :sut, cookies: _) = newClient({'GET /settings/public': recorded(name)});

        final facts = await sut.getFacts();

        expect(facts.baseUrl, seerr);
        expect(facts.name, isNotEmpty);
        expect(facts.hasFilms4k, isTrue);
        expect(facts.hasSeries4k, isFalse);
        expect(facts.takesSingleSeasons, isTrue);
      });
    }

    test('goes where it was sent', () async {
      final (server: _, :sut, cookies: _) = newClient({
        'GET /settings/public': ApiResponse(
          200,
          recordedBody('settings-public'),
          Uri.parse('https://seerr/api/v1/settings/public'),
        ),
      });

      expect((await sut.getFacts()).baseUrl, Uri.parse('https://seerr'));
    });

    for (final (reason, answer, matcher) in [
      ('something else', {'Version': '12.4.0'}, refuses(Refusal.notSeerr)),
      ('a page', const FormatException('<html>'), refuses(Refusal.notSeerr)),
      ('nothing there', 404, refuses(Refusal.notSeerr)),
      ('one that is not set up', {'initialized': false}, refuses(Refusal.notSetUp)),
      ('one that belongs to Plex', {'initialized': true, 'mediaServerType': 1}, refuses(Refusal.otherKind)),
      ('a proxy that waits for it', 502, throwsA(isA<SeerrUnreachable>())),
      ('silence', const ServerUnreachable('http://seerr:5055 refused'), throwsA(isA<SeerrUnreachable>())),
    ]) {
      test('finds $reason', () async {
        final (server: _, :sut, cookies: _) = newClient({'GET /settings/public': answer});

        await expectLater(sut.getFacts(), matcher);
      });
    }

    test('leaves a certificate to whoever asked', () async {
      final (server: _, :sut, cookies: _) = newClient({'GET /settings/public': const CertificateNotTrusted('seerr')});

      await expectLater(sut.getFacts(), throwsA(isA<CertificateNotTrusted>()));
    });
  });

  group('signing in by code', () {
    const initiate = 'POST /auth/jellyfin/quickconnect/initiate';
    const authenticate = 'POST /auth/jellyfin/quickconnect/authenticate';

    test('has the code confirmed, and keeps the session', () async {
      final (:server, :sut, :cookies) = newClient({
        initiate: recorded('initiate'),
        authenticate: withSession(recordedBody('authenticate-new-person')),
      }, cookie: null);
      final codes = <String>[];

      await sut.signInByCode((code) async {
        codes.add(code);
        return true;
      });

      expect(codes, ['242149']);
      expect(server.requests.last.body, {'secret': recordedBody('initiate')['secret']});
      expect(sut.cookie, 's%3Aone.a');
      expect(cookies, ['s%3Aone.a']);
    });

    for (final (reason, answers, isApproved, refusal) in [
      ('is too old for it', {initiate: recorded('initiate-2.7.3')}, true, Refusal.quickConnectUnknown),
      ('cannot reach the server', {initiate: 500}, true, Refusal.noJellyfin),
      ('answers nonsense', {initiate: const <String, Object?>{}}, true, Refusal.signInFailed),
      ('belongs to another server', {initiate: recorded('initiate')}, false, Refusal.otherServer),
      (
        'never saw the code confirmed',
        {initiate: recorded('initiate'), authenticate: recorded('authenticate-not-approved')},
        true,
        Refusal.otherServer,
      ),
      ('takes nobody new', {initiate: recorded('initiate'), authenticate: 403}, true, Refusal.noAccount),
      ('gives up', {initiate: recorded('initiate'), authenticate: 500}, true, Refusal.signInFailed),
      (
        'cannot write its database',
        {initiate: recorded('initiate'), authenticate: recorded('authenticate-new-person')},
        true,
        Refusal.needsRestart,
      ),
    ]) {
      test('fails when it $reason: ${refusal.name}', () async {
        final (server: _, :sut, cookies: _) = newClient({
          for (final MapEntry(:key, :value) in answers.entries)
            key: value is int ? ApiResponse(value, const {'message': 'No'}) : value,
        }, cookie: null);

        await expectLater(sut.signInByCode((_) async => isApproved), refuses(refusal));
        expect(sut.cookie, isNull);
      });
    }
  });

  group('signing in by password', () {
    test('sends the name in place of an e-mail', () async {
      final (:server, :sut, :cookies) = newClient({'POST /auth/jellyfin': withSession(recordedBody('auth-me-asker'))});

      await sut.signInByPassword(name: 'asker', password: 'secret');

      expect(server.requests.single.body, {'username': 'asker', 'password': 'secret', 'email': 'asker'});
      // The session of before stays at home.
      expect(server.requests.single.headers, isNot(contains('Cookie')));
      expect(cookies, ['s%3Aone.a']);
    });

    for (final (response, refusal) in [
      (recorded('sign-in-wrong-password'), Refusal.wrongPassword),
      (const ApiResponse(403, {'message': 'Access denied.'}), Refusal.noAccount),
      (const ApiResponse(404, {'message': 'INVALID_URL'}), Refusal.noJellyfin),
      (const ApiResponse(502, {'message': 'NO_ANSWER'}), Refusal.noJellyfin),
      (const ApiResponse(500, {'error': 'Jellyfin login is disabled'}), Refusal.signInOff),
      (const ApiResponse(500, {'message': 'Something went wrong.'}), Refusal.signInFailed),
      (recorded('auth-me-asker'), Refusal.needsRestart),
    ]) {
      test('fails with ${response.statusCode}: ${refusal.name}', () async {
        final (server: _, :sut, cookies: _) = newClient({'POST /auth/jellyfin': response}, cookie: null);

        await expectLater(sut.signInByPassword(name: 'asker', password: 'x'), refuses(refusal));
      });
    }
  });

  group('a refusal', () {
    final asked = TitleRequest(
      id: 25,
      title: series,
      status: RequestStatus.waiting,
      is4k: false,
      askerId: 2,
      askerName: 'asker',
      askedAt: DateTime.utc(2026),
      changedAt: DateTime.utc(2026),
      seasons: const [1],
    );
    Future<void> askFilm(SeerrClient sut) => sut.ask(film, is4k: false);
    Future<void> change(SeerrClient sut) => sut.changeSeasons(asked, [2]);
    Future<void> withdraw(SeerrClient sut) => sut.withdraw(25);
    Future<void> approve(SeerrClient sut) => sut.decide(25, isApproved: true);
    Future<void> decline(SeerrClient sut) => sut.decide(25, isApproved: false);
    Future<void> retry(SeerrClient sut) => sut.retry(25);

    for (final (name, call, action, refusal) in [
      ('ask-not-allowed-film', 'POST /request', askFilm, Refusal.notAllowed),
      ('ask-limit-films', 'POST /request', askFilm, Refusal.limitUsed),
      ('ask-limit-seasons', 'POST /request', askFilm, Refusal.limitUsed),
      ('ask-blocked', 'POST /request', askFilm, Refusal.blocked),
      ('ask-blocked-2.7.3', 'POST /request', askFilm, Refusal.blocked),
      ('ask-already-asked', 'POST /request', askFilm, Refusal.taken),
      ('ask-nothing-left', 'POST /request', askFilm, Refusal.nothingLeft),
      ('ask-unknown-film', 'POST /request', askFilm, Refusal.noDetails),
      ('ask-session-ended', 'POST /request', askFilm, Refusal.unclear),
      ('auth-me-without-cookie', 'POST /request', askFilm, Refusal.unclear),
      ('ask-nothing-left', 'PUT /request/25', change, Refusal.nothingLeft),
      ('withdraw-unknown', 'PUT /request/25', change, Refusal.gone),
      ('withdraw-too-late', 'DELETE /request/25', withdraw, Refusal.tooLate),
      ('withdraw-unknown', 'DELETE /request/25', withdraw, Refusal.gone),
      ('approve-not-allowed', 'POST /request/25/approve', approve, Refusal.unclear),
      ('approve-too-late', 'POST /request/25/approve', approve, Refusal.decided),
      ('approve-unknown', 'POST /request/25/decline', decline, Refusal.gone),
      ('retry-not-failed', 'POST /request/25/retry', retry, Refusal.decided),
    ]) {
      test('$name of $call is ${refusal.name}', () async {
        final (server: _, :sut, cookies: _) = newClient({call: recorded(name)});

        await expectLater(action(sut), refuses(refusal));
      });
    }

    test('of an unknown title is about its details', () async {
      final (server: _, :sut, cookies: _) = newClient({'GET /movie/603': recorded('film-unknown')});

      await expectLater(sut.getTitle(film, language: _english), refuses(Refusal.noDetails));
    });

    test('of something thrown away at once is about its details', () async {
      final (server: _, :sut, cookies: _) = newClient({
        'POST /request': const ApiResponse(201, {'status': 2, 'type': 'tv', 'is4k': false}),
      });

      await expectLater(sut.ask(series, is4k: false, seasons: [1]), refuses(Refusal.noDetails));
    });

    test('nobody thought of stays what it is', () async {
      final (server: _, :sut, cookies: _) = newClient({
        'GET /auth/me': const ApiResponse(429, {'message': 'Too many'}),
      });

      await expectLater(sut.getMe(), throwsA(isA<RequestRejected>()));
    });
  });

  group('changing something', () {
    test('asks for a film without seasons, and for a series with them', () async {
      final (:server, :sut, cookies: _) = newClient({
        'POST /request': Sequence([recorded('ask-film'), recorded('ask-seasons')]),
      });

      final request = await sut.ask(film, is4k: true);
      await sut.ask(series, is4k: false, seasons: [1, 2]);

      expect(request.title, film);
      expect(server.requests.map((request) => request.body), [
        {'mediaType': 'movie', 'mediaId': 603, 'is4k': true},
        {
          'mediaType': 'tv',
          'mediaId': 1396,
          'is4k': false,
          'seasons': [1, 2],
        },
      ]);
    });

    test('is done with an answer that says nothing', () async {
      final (:server, :sut, cookies: _) = newClient({'DELETE /request/25': recorded('withdraw')});

      await sut.withdraw(25);

      expect(server.requests, hasLength(1));
    });

    test('proves once where it comes from, when that is wanted', () async {
      const refused = ApiResponse(403, {'message': 'invalid csrf token'});
      final (:server, :sut, cookies: _) = newClient({
        'POST /request/25/approve': Sequence([refused, recorded('approve')]),
        'POST /request/26/approve': recorded('approve'),
        'GET /settings/public': ApiResponse(200, recordedBody('settings-public'), null, const {
          '_csrf': 'half',
          'XSRF-TOKEN': 'other',
        }),
      });

      await sut.decide(25, isApproved: true);
      await sut.decide(26, isApproved: true);

      expect(server.requests, hasLength(4));
      for (final request in server.requests.skip(2)) {
        expect(request.headers, {'Cookie': 'connect.sid=s%3Aold.a; _csrf=half', 'X-XSRF-TOKEN': 'other'});
      }
    });

    test('does not go on for ever when the proof is refused', () async {
      final (:server, :sut, cookies: _) = newClient({
        'POST /request/25/retry': const ApiResponse(403, {'message': 'invalid csrf token'}),
        'GET /settings/public': recorded('settings-public'),
      });

      await expectLater(sut.retry(25), throwsA(isA<RequestRejected>()));
      expect(server.requests, hasLength(3));
    });
  });

  group('a session', () {
    test('that was renewed is taken over', () async {
      final (:server, :sut, :cookies) = newClient({
        'GET /auth/me': withSession(recordedBody('auth-me-asker'), session: 's%3Anew.b'),
      });

      await sut.getMe();
      await sut.getMe();

      expect(cookies, ['s%3Anew.b']);
      expect(server.requests.last.headers['Cookie'], 'connect.sid=s%3Anew.b');
    });
  });

  group('something in front of it', () {
    for (final (reason, answer) in [
      ('answers with a page', const FormatException('<html>')),
      ('says that it is away', const ApiResponse(503, {'message': 'away'})),
      ('answers with nothing', 200),
      ('wants another sign-in', 401),
    ]) {
      test('$reason: nobody can reach it', () async {
        final (server: _, :sut, cookies: _) = newClient({'GET /auth/me': answer});

        await expectLater(sut.getMe(), throwsA(isA<SeerrUnreachable>()));
      });
    }
  });

  test('waits no longer than it should', () async {
    final timers = HeldTimers();
    await timers.run(() async {
      final (server: _, :sut, cookies: _) = newClient({'GET /auth/me': Completer<Object?>()});
      final failed = expectLater(sut.getMe(), throwsA(isA<SeerrUnreachable>()));

      expect(timers.delays, [seerrTimeout]);
      await timers.elapse(seerrTimeout);
      await failed;
    });
  });

  test('never says in an error where it is, or what was searched for', () async {
    const unreachable = ServerUnreachable('http://seerr:5055/api/v1/search?query=embarrassing');
    for (final answer in [unreachable, const FormatException('embarrassing at seerr:5055'), 401, 503, 200]) {
      final (server: _, :sut, cookies: _) = newClient({'GET /search': answer});

      await expectLater(
        sut.getCards(SeerrList.search('embarrassing'), page: 1, language: _english),
        throwsA(predicate((error) => !'$error'.contains('embarrassing') && !'$error'.contains('5055'))),
      );
    }
  });

  group('rows of Discover', () {
    test('are those that are switched on and known, without what is in the library', () async {
      final (server: _, :sut, cookies: _) = newClient({'GET /settings/discover': recorded('discover-rows')});

      final rows = await sut.getRows();

      expect(rows.map((row) => row.kind), [
        ShelfKind.trending,
        ShelfKind.popularFilms,
        ShelfKind.filmGenres,
        ShelfKind.upcomingFilms,
        ShelfKind.studios,
        ShelfKind.popularSeries,
        ShelfKind.seriesGenres,
        ShelfKind.upcomingSeries,
        ShelfKind.networks,
      ]);
    });

    for (final (type, data, path, query) in [
      (13, '9715', '/discover/movies', {'keywords': '9715'}),
      (14, '28', '/discover/movies', {'genre': '28'}),
      (15, '9715,1', '/discover/tv', {'keywords': '9715,1'}),
      (16, '18', '/discover/tv', {'genre': '18'}),
      (17, 'heat', '/search', {'query': 'heat', 'language': 'en'}),
      (18, '2', '/discover/movies/studio/2', {'language': 'en'}),
      (19, '213', '/discover/tv/network/213', {'language': 'en'}),
      (20, 'GB,8|337', '/discover/movies', {'watchRegion': 'GB', 'watchProviders': '8|337'}),
      (21, 'GB,8', '/discover/tv', {'watchRegion': 'GB', 'watchProviders': '8'}),
    ]) {
      test('of the kind $type ask $path', () async {
        final (:server, :sut, cookies: _) = newClient({
          'GET /settings/discover': [
            {'id': 3, 'type': type, 'enabled': true, 'title': 'Mine', 'data': data},
          ],
          'GET $path': recorded('trending'),
        });

        final row = (await sut.getRows()).single;
        await sut.getCards(row.list!, page: 1, language: _english);

        expect((row.id, row.kind, row.name), (3, ShelfKind.outsideRow, 'Mine'));
        expect(server.requests.last.uri.queryParameters, {...query, 'page': '1'});
      });
    }

    for (final row in const [
      {'id': 1, 'type': 4, 'enabled': false},
      {'id': 1, 'type': 1, 'enabled': true},
      {'id': 1, 'type': 99, 'enabled': true, 'data': 'x'},
      {'id': 1, 'type': 14, 'enabled': true},
    ]) {
      test('leave out $row', () async {
        final (server: _, :sut, cookies: _) = newClient({
          'GET /settings/discover': [row],
        });

        expect(await sut.getRows(), isEmpty);
      });
    }
  });

  group('subjects', () {
    test('of films are asked for', () async {
      final (:server, :sut, cookies: _) = newClient({'GET /genres/movie': recorded('genres-of-films')});

      final genres = await sut.getSubjects(OutsideKind.filmGenre, language: _english);

      expect(genres.map((genre) => genre.name), ['Action', 'Adventure', 'Animation']);
      expect(genres.first.outside, (kind: OutsideKind.filmGenre, number: 28));
      expect(server.requests, hasLength(1));
    });

    test('that are studios or networks are known', () async {
      final (:server, :sut, cookies: _) = newClient(const {});

      final networks = await sut.getSubjects(OutsideKind.network, language: _english);

      expect(networks.first.outside, (kind: OutsideKind.network, number: 213));
      expect(server.requests, isEmpty);
    });
  });

  group('requests', () {
    for (final (personId, isWaitingOnly, path, query) in [
      (2, false, '/user/2/requests', const <String, String>{}),
      (null, false, '/request', {'filter': 'all', 'sort': 'added'}),
      (null, true, '/request', {'filter': 'pending', 'sort': 'added'}),
    ]) {
      test('of $path${isWaitingOnly ? ' that wait' : ''} come in pages', () async {
        final (:server, :sut, cookies: _) = newClient({'GET $path': recorded('requests-own')});

        final page = await sut.getRequests(personId: personId, isWaitingOnly: isWaitingOnly, start: 20, limit: 20);

        expect(page.total, 5);
        expect(server.requests.single.uri.queryParameters, {'take': '20', 'skip': '20', ...query});
      });
    }

    test('that wait are counted', () async {
      final (server: _, :sut, cookies: _) = newClient({'GET /request/count': recorded('requests-count')});

      expect(await sut.countWaiting(), 4);
    });
  });

  group('pictures', () {
    const small = '/imageproxy/tmdb/t/p/w185/a.jpg';
    final onPage = 'http://seerr:5055/_next/image?url=https%3A%2F%2Fimage.tmdb.org%2Ft%2Fp%2Fw185%2Fa.jpg&w=256&q=75';

    // A proxy may want people to sign in first for everything but the questions of apps.
    const page = ApiResponse(200, null, null, {}, 'text/html');

    for (final (reason, way, answers) in [
      ('when it hands them on', PictureWay.service, {'GET $small': aPicture}),
      ('when it does not', PictureWay.page, {'GET $small': 404, 'GET $onPage': aPicture}),
      ('when neither has any', PictureWay.internet, {'GET $small': 404, 'GET $onPage': 400}),
      ('when a page to sign in at comes instead', PictureWay.internet, {'GET $small': page, 'GET $onPage': page}),
    ]) {
      test('come from the ${way.name} $reason', () async {
        final (:server, :sut, cookies: _) = newClient({
          'GET /backdrops': const ['/a.jpg', '/b.jpg'],
        });
        server.answers.addAll(answers);

        expect(await sut.findPictureWay(), way);
        // The session is nobody else's business.
        expect(server.requests.skip(1).map((request) => request.headers), everyElement(isEmpty));
      });
    }

    for (final (width, way, address) in [
      (180, PictureWay.service, 'http://seerr:5055/imageproxy/tmdb/t/p/w185/a.jpg'),
      (300, PictureWay.internet, 'https://image.tmdb.org/t/p/w342/a.jpg'),
      (1280, PictureWay.internet, 'https://image.tmdb.org/t/p/w1280/a.jpg'),
      (3840, PictureWay.internet, 'https://image.tmdb.org/t/p/w1280/a.jpg'),
      (100, PictureWay.page, onPage),
    ]) {
      test('$width wide from the ${way.name}', () {
        final (server: _, :sut, cookies: _) = newClient(const {});

        expect('${sut.pictureUri('a.jpg', width: width, way: way)}', address);
      });
    }
  });

  group('the rights of', () {
    SeerrPerson newPerson(int permissions) => SeerrPerson(id: 1, serverUserId: null, permissions: permissions);

    for (final (who, permissions, films, series, in4k, atOnce, decides, seesOthers) in [
      ('nobody in particular', 0, false, false, false, false, false, false),
      ('the owner', 2, true, true, true, true, true, true),
      ('someone who may ask', 32, true, true, false, false, false, false),
      ('someone who may ask for films', 262144, true, false, false, false, false, false),
      ('someone who may ask for series', 524288, false, true, false, false, false, false),
      ('someone who may ask for 4K too', 32 | 1024, true, true, true, false, false, false),
      ('someone trusted', 32 | 128, true, true, false, true, false, false),
      ('someone who decides', 32 | 16, true, true, false, true, true, true),
      ('someone who sees the others', 32 | 16384, true, true, false, false, false, true),
    ]) {
      test('$who are read from $permissions', () {
        final person = newPerson(permissions);

        expect(person.canAsk(OutsideKind.film), films);
        expect(person.canAsk(OutsideKind.series), series);
        expect(person.canAsk(OutsideKind.film, is4k: true), in4k);
        expect(person.canAsk(OutsideKind.person), isFalse);
        expect(person.isApprovedAtOnce(OutsideKind.film), atOnce);
        expect(person.canDecide, decides);
        expect(person.canSeeOthers, seesOthers);
      });
    }

    test('someone whose films are approved at once waits for series', () {
      final person = newPerson(32 | 256);

      expect(person.isApprovedAtOnce(OutsideKind.film), isTrue);
      expect(person.isApprovedAtOnce(OutsideKind.series), isFalse);
      expect(person.isApprovedAtOnce(OutsideKind.film, is4k: true), isFalse);
    });
  });
}

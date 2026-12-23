import 'dart:async';
import 'dart:convert';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'seerr_recordings.dart';
import 'seerr_server.dart';

Matcher refuses(Refusal reason) => throwsA(isA<SeerrRefused>().having((error) => error.reason, 'reason', reason));

const _limits = {'MaxParentalRating': 12};

void main() {
  final beside = Uri.parse('http://home:5055');
  final elsewhere = Uri.parse('https://requests.example.org');

  /// To a server that is at home, from somewhere else.
  KnownAddresses takenAway() => KnownAddresses([
    Uri.parse('http://home:8096'),
    Uri.parse('https://films.example.org'),
  ], check: (address) async => address.host == 'home' ? const ServerUnreachable('a stranger') : null);

  ({SeerrServer server, SeerrConnection sut, RequestsStore store, MemoryStore kept, Profile profile}) newContext({
    Map<String, Object?> answers = const {},
    Uri? address,
    String? cookie,
    Uri? cookieFor,
    bool isOff = false,
    bool Function()? isKnown,
    String serverAddress = 'http://home:8096',
    ServerRoute? route,
  }) {
    final server = SeerrServer(answers);
    final kept = MemoryStore();
    final store = RequestsStore(kept);
    final person = newAccount();
    if (address != null) {
      unawaited(store.setAddress('s1', address));
    }
    if (cookie != null) {
      server.sessions.add(cookie);
      unawaited(store.setCookie(person.id, cookie, url: cookieFor ?? address!));
    }
    if (isOff) {
      unawaited(store.forget(person.id, isOff: true));
    }
    final client = server.client(address: serverAddress, route: route);
    final profile = Profile(client: client, logger: MemoryLogger());
    final sut = SeerrConnection(
      transport: server,
      store: store,
      account: person,
      client: client,
      own: OwnAccount(client: client, userId: person.userId),
      profile: profile,
      isKnown: isKnown ?? () => true,
      logger: MemoryLogger(),
    );
    return (server: server, sut: sut, store: store, kept: kept, profile: profile);
  }

  void limit(SeerrServer server) => server.answers['GET /Users/Me'] = {'Id': theirId, 'Policy': _limits};

  group('isBeside', () {
    for (final (server, url, expected) in [
      ('http://home:8096', 'http://home:5055', true),
      ('http://home:8096', 'https://home:5055', true),
      ('https://home', 'https://home/requests', true),
      ('https://home', 'http://home:5055', false),
      ('http://home:8096', 'http://other:5055', false),
      ('http://10.0.0.5:8096', 'http://10.0.0.6:5055', false),
    ]) {
      test('$url is ${expected ? '' : 'not '}beside $server', () {
        expect(isBeside(Uri.parse(server), Uri.parse(url)), expected);
      });
    }
  });

  group('RequestsStore', () {
    test('gives a session only to the address it is for', () async {
      final store = RequestsStore(MemoryStore());
      await store.setCookie('s1/u1', 'one', url: beside);

      expect(store.cookieOf('s1/u1', url: beside), 'one');
      expect(store.cookieOf('s1/u1', url: elsewhere), isNull);
      expect(store.cookieOf('s1/u2', url: beside), isNull);
      expect(store.hasSession('s1/u1'), isTrue);
    });

    test('keeps that someone does not want it, until they connect', () async {
      final store = RequestsStore(MemoryStore());
      await store.setCookie('s1/u1', 'one', url: beside);

      await store.forget('s1/u1', isOff: true);
      expect((store.isOff('s1/u1'), store.hasSession('s1/u1')), (true, false));

      await store.setCookie('s1/u1', 'two', url: beside);
      expect(store.isOff('s1/u1'), isFalse);
    });

    for (final value in ['', '{', '[]', '"text"', '{"url": 5}', '{"isOff": "yes", "cookie": 1}']) {
      test('takes $value for nothing', () {
        final store = RequestsStore(MemoryStore({'requests/s1': value, 's1/u1/requests': value}));

        expect(store.addressOf('s1'), isNull);
        expect(store.cookieOf('s1/u1', url: beside), isNull);
        expect(store.hasSession('s1/u1'), isFalse);
        expect(store.isOff('s1/u1'), isFalse);
      });
    }

    test('goes with the person, and leaves the server to the others', () async {
      final kept = MemoryStore();
      final store = RequestsStore(kept);
      final accounts = AccountStore(kept);
      await accounts.signIn(newAccount(), address: Uri.parse('http://home:8096'));
      await store.setAddress('s1', beside);
      await store.setCookie(newAccount().id, 'one', url: beside);

      await accounts.remove(newAccount());

      expect(kept.values.keys.where((key) => key.contains('requests')), ['requests/s1']);
    });
  });

  group('without an address', () {
    test('nobody is asked anything', () async {
      final (:server, :sut, store: _, kept: _, :profile) = newContext();

      sut.start();
      await profile.load();
      await pumpEventQueue();

      expect(server.asked, isEmpty);
      expect(server.requests.where((request) => request.uri.port == seerrPort), isEmpty);
      expect(sut.state.value, SeerrState.off);
      expect(sut.pictureUri('a.jpg', width: 300), isNull);
      await expectLater(sut.run((service) => service.countWaiting()), refuses(Refusal.notAllowed));
    });
  });

  group('someone with a session', () {
    test('is there at once, and nothing is asked before it is needed', () async {
      final (:server, :sut, store: _, kept: _, :profile) = newContext(address: beside, cookie: 'one');

      sut.start();
      expect(sut.state.value, SeerrState.on);
      await profile.load();
      await pumpEventQueue();

      expect(server.asked, isEmpty);
      expect(sut.facts, isNull);
      expect(sut.pictureUri('a.jpg', width: 300), isNotNull);
    });

    test('is asked for once, however many questions there are', () async {
      final (:server, :sut, store: _, kept: _, profile: _) = newContext(address: beside, cookie: 'one');
      server.answers['GET /api/v1/request/count'] = server.forThem({'pending': 3});
      sut.start();

      final counts = await Future.wait([for (var i = 0; i < 3; i++) sut.run((service) => service.countWaiting())]);

      expect(counts, [3, 3, 3]);
      expect(server.asked.where((call) => !call.endsWith('count')), [
        'GET /auth/me',
        'GET /settings/public',
        'GET /backdrops',
      ]);
      expect((sut.facts!.name, sut.person!.id, sut.pictureWay), ('Seerr', 2, PictureWay.service));
      expect('${sut.pictureUri('b.jpg', width: 300)}', 'http://home:5055/imageproxy/tmdb/t/p/w342/b.jpg');
    });

    test('waits one trip for who they are and what it can do, and for pictures only where there are some', () async {
      final (:server, :sut, store: _, kept: _, profile: _) = newContext(address: beside, cookie: 'one');
      final (facts, backdrops) = (Completer<Object?>(), Completer<Object?>());
      server.answers.addAll({
        'GET /api/v1/request/count': server.forThem({'pending': 3}),
        'GET /api/v1/settings/public': facts,
        'GET /api/v1/backdrops': backdrops,
      });
      sut.start();

      final count = sut.runWithoutPictures((service) => service.countWaiting());
      await pumpEventQueue();
      expect(server.asked, unorderedEquals(['GET /auth/me', 'GET /settings/public']));
      facts.complete(recordedBody('settings-public'));
      expect(await count, 3);
      expect(server.asked, isNot(contains('GET /backdrops')));

      final asked = server.asked.length;
      var isDone = false;
      final withPictures = sut.run((service) => service.countWaiting()).whenComplete(() => isDone = true);
      await pumpEventQueue();
      expect(server.asked.skip(asked), unorderedEquals(['GET /backdrops', 'GET /request/count']));
      expect(isDone, isFalse);
      backdrops.complete(const ['/a.jpg']);
      await withPictures;
      expect(sut.pictureWay, PictureWay.service);
    });

    test('is asked again for the way of pictures after it was away', () async {
      final (:server, :sut, store: _, kept: _, profile: _) = newContext(
        address: beside,
        cookie: 'one',
        answers: {'GET /api/v1/settings/public': 503},
      );
      server.answers['GET /api/v1/request/count'] = server.forThem({'pending': 3});
      sut.start();
      await expectLater(sut.run((service) => service.countWaiting()), throwsA(isA<SeerrUnreachable>()));
      expect(sut.pictureWay, PictureWay.page);

      server.answers['GET /api/v1/settings/public'] = recorded('settings-public');
      await sut.run((service) => service.countWaiting());

      expect(sut.pictureWay, PictureWay.service);
    });

    test('is tried again after a failure', () async {
      final (:server, :sut, store: _, kept: _, profile: _) = newContext(
        address: beside,
        cookie: 'one',
        answers: {
          'GET /api/v1/auth/me': Sequence([503, recorded('auth-me-asker')]),
        },
      );
      server.answers['GET /api/v1/request/count'] = server.forThem({'pending': 3});
      sut.start();

      await expectLater(sut.run((service) => service.countWaiting()), throwsA(isA<SeerrUnreachable>()));
      expect(sut.state.value, SeerrState.on);

      expect(await sut.run((service) => service.countWaiting()), 3);
    });

    test('goes on when nobody knows which way pictures come', () async {
      final (:server, :sut, store: _, kept: _, profile: _) = newContext(
        address: beside,
        cookie: 'one',
        answers: {
          'GET /api/v1/backdrops': const ApiResponse(500, {'message': 'No'}),
        },
      );
      server.answers['GET /api/v1/request/count'] = server.forThem({'pending': 3});
      sut.start();

      expect(await sut.run((service) => service.countWaiting()), 3);
      expect(sut.pictureWay, PictureWay.page);
    });

    test('keeps the new one it is given', () async {
      final (:server, :sut, :store, kept: _, profile: _) = newContext(address: beside, cookie: 'one');
      server.answers['GET /api/v1/request/count'] = ApiResponse(200, {'pending': 0}, null, {'connect.sid': 'two'});
      sut.start();

      await sut.run((service) => service.countWaiting());

      expect(store.cookieOf(newAccount().id, url: beside), 'two');
    });

    test('hears again what they may do', () async {
      final (:server, :sut, store: _, kept: _, profile: _) = newContext(address: beside, cookie: 'one');
      sut.start();
      await sut.refreshPerson();
      expect(sut.person!.canDecide, isFalse);
      server.me = {...server.me, 'permissions': 2};

      await sut.refreshPerson();

      expect(sut.person!.canDecide, isTrue);
    });
  });

  group('a session that has ended', () {
    test('is renewed once for all who wait', () async {
      final (:server, :sut, :store, kept: _, profile: _) = newContext(address: beside, cookie: 'one');
      server.answers['GET /api/v1/request/count'] = server.forThem({'pending': 3});
      sut.start();
      await sut.run((service) => service.countWaiting());
      server.sessions.clear();

      final counts = await Future.wait([for (var i = 0; i < 3; i++) sut.run((service) => service.countWaiting())]);

      expect(counts, [3, 3, 3]);
      expect(server.signIns, 1);
      expect(server.to('/QuickConnect/Authorize').single.uri.queryParameters, {'code': '242149', 'userId': theirId});
      expect(store.cookieOf(newAccount().id, url: beside), server.sessions.single);
    });

    test('is not taken for a missing right by whoever hears of it late', () async {
      final (:server, :sut, store: _, kept: _, profile: _) = newContext(address: beside, cookie: 'one');
      final late = Completer<Object?>();
      server.answers['GET /api/v1/request/count'] = server.forThem({'pending': 3});
      sut.start();
      await sut.run((service) => service.countWaiting());
      server.sessions.clear();

      var isFirst = true;
      final slow = sut.run((service) async {
        if (isFirst) {
          isFirst = false;
          await late.future;
          throw const SeerrRefused(Refusal.unclear);
        }
        return service.countWaiting();
      });
      await sut.run((service) => service.countWaiting());
      late.complete();

      expect(await slow, 3);
      expect(server.signIns, 1);
    });

    test('at the start is renewed before anything is asked', () async {
      final (:server, :sut, store: _, kept: _, profile: _) = newContext(address: beside, cookie: 'one');
      server.sessions.clear();
      server.answers['GET /api/v1/request/count'] = server.forThem({'pending': 3});
      sut.start();

      expect(await sut.run((service) => service.countWaiting()), 3);
      expect(server.asked.where((call) => call == 'GET /request/count'), hasLength(1));
    });

    for (final (reason, answers) in [
      ('Quick Connect is off', {'GET /QuickConnect/Enabled': false}),
      ('its database is broken', {authenticate: recorded('authenticate-new-person')}),
      ('it is for another server', {'POST /QuickConnect/Authorize': 404}),
    ]) {
      test('waits for the person when $reason, and does not go on trying', () async {
        final (:server, :sut, :store, kept: _, profile: _) = newContext(
          address: beside,
          cookie: 'one',
          answers: answers,
        );
        server.sessions.clear();
        sut.start();

        await expectLater(sut.run((service) => service.countWaiting()), refuses(Refusal.signedOut));
        expect(sut.state.value, SeerrState.signedOut);
        final before = server.asked.length;
        await expectLater(sut.run((service) => service.countWaiting()), refuses(Refusal.signedOut));

        expect(server.asked, hasLength(before));
        expect(store.isOff(newAccount().id), isFalse);
      });
    }

    for (final (where, server, address, state) in [
      (
        'on another host, where a certificate says that it is still the same',
        'http://home:8096',
        elsewhere,
        SeerrState.on,
      ),
      (
        'on another host, where anybody could answer',
        'http://home:8096',
        Uri.parse('http://other:5055'),
        SeerrState.signedOut,
      ),
      ('at home, with the server reached over https', 'https://films.example.org', beside, SeerrState.signedOut),
    ]) {
      test('${state == SeerrState.on ? 'is renewed' : 'waits for the person'} $where', () async {
        final (server: service, :sut, store: _, kept: _, profile: _) = newContext(
          address: address,
          cookie: 'one',
          serverAddress: server,
        );
        service.sessions.clear();
        sut.start();

        await sut.refreshPerson().then<void>((_) {}, onError: (_) {});

        expect(sut.state.value, state);
        expect(service.to('/QuickConnect/Authorize'), hasLength(state == SeerrState.on ? 1 : 0));
      });
    }

    test('is not renewed by whoever is where the server was at home', () async {
      final (:server, :sut, store: _, kept: _, :profile) = newContext(
        address: beside,
        cookie: 'one',
        route: takenAway(),
      );
      profile.user.value = const UserDto({'Id': theirId, 'Policy': <String, Object?>{}});
      server.sessions.clear();
      sut.start();

      await expectLater(sut.refreshPerson(), refuses(Refusal.signedOut));

      expect(server.asked, isNot(contains('POST /auth/jellyfin/quickconnect/initiate')));
      expect(server.to('/QuickConnect/Authorize'), isEmpty);
    });

    test('stays when the service cannot reach the server just now', () async {
      final (:server, :sut, store: _, kept: _, profile: _) = newContext(
        address: beside,
        cookie: 'one',
        answers: {
          initiate: const ApiResponse(500, {'message': 'No'}),
        },
      );
      server.sessions.clear();
      sut.start();

      await expectLater(sut.run((service) => service.countWaiting()), refuses(Refusal.noJellyfin));

      expect(sut.state.value, SeerrState.on);
    });
  });

  test('a missing right is one, once it is certain who they are', () async {
    final (:server, :sut, store: _, kept: _, profile: _) = newContext(address: beside, cookie: 'one');
    server.answers['GET /api/v1/request/count'] = ended;
    sut.start();

    await expectLater(sut.run((service) => service.countWaiting()), refuses(Refusal.notAllowed));

    expect(server.signIns, 0);
    expect(sut.state.value, SeerrState.on);
  });

  group('someone without a session', () {
    test('is signed in beside the server', () async {
      final (:server, :sut, :store, kept: _, :profile) = newContext(address: beside);
      sut.start();
      expect(sut.state.value, SeerrState.off);

      await profile.load();
      await pumpEventQueue();

      expect(sut.state.value, SeerrState.on);
      expect(store.cookieOf(newAccount().id, url: beside), server.sessions.single);
    });

    for (final (reason, server, address) in [
      ('on another host', 'http://home:8096', 'http://other:5055'),
      ('less protected than the server', 'https://home', 'http://home:5055'),
    ]) {
      test('has to say so $reason', () async {
        final (server: service, :sut, store: _, kept: _, :profile) = newContext(
          address: Uri.parse(address),
          serverAddress: server,
        );
        sut.start();

        await profile.load();
        await pumpEventQueue();

        expect(service.asked, isEmpty);
        expect(service.to('/QuickConnect/Authorize'), isEmpty);
        expect(sut.state.value, SeerrState.off);
      });
    }

    test('is not signed in by whoever is where the server was at home', () async {
      final (:server, :sut, store: _, kept: _, :profile) = newContext(address: beside, route: takenAway());
      profile.user.value = const UserDto({'Id': theirId, 'Policy': <String, Object?>{}});

      sut.start();
      await pumpEventQueue();

      expect(server.asked, isEmpty);
      expect(server.to('/QuickConnect/Authorize'), isEmpty);
      expect(sut.state.value, SeerrState.off);
    });

    test('stays out after they left', () async {
      final (:server, :sut, store: _, kept: _, :profile) = newContext(address: beside, isOff: true);
      sut.start();

      await profile.load();
      await pumpEventQueue();

      expect(server.asked, isEmpty);
      expect(sut.state.value, SeerrState.off);
    });

    test('is left in peace when they have no account there', () async {
      final (:server, :sut, store: _, kept: _, :profile) = newContext(
        address: beside,
        answers: {
          authenticate: const ApiResponse(403, {'message': 'Access denied.'}),
        },
      );
      sut.start();

      await profile.load();
      await profile.reload();
      await pumpEventQueue();

      expect(sut.state.value, SeerrState.off);
      expect(server.asked.where((call) => call.endsWith('initiate')), hasLength(1));
    });

    test('has to sign in again when it moved to where nobody is signed in unasked', () async {
      final (:server, :sut, store: _, kept: _, :profile) = newContext(
        address: elsewhere,
        cookie: 'one',
        cookieFor: beside,
      );
      sut.start();

      await profile.load();
      await pumpEventQueue();

      expect(sut.state.value, SeerrState.signedOut);
      expect(server.asked, isEmpty);
    });
  });

  group('connecting', () {
    test('signs in and remembers it', () async {
      final (:server, :sut, :store, kept: _, profile: _) = newContext();
      sut.start();

      await sut.connect(beside);

      expect(sut.state.value, SeerrState.on);
      expect(sut.address, beside);
      expect(store.cookieOf(newAccount().id, url: beside), server.sessions.single);
      expect(server.asked, [
        'POST /auth/jellyfin/quickconnect/initiate',
        'POST /auth/jellyfin/quickconnect/authenticate',
        'GET /auth/me',
      ]);
    });

    test('with a password uses the name the server has for them now', () async {
      final (:server, :sut, store: _, kept: _, :profile) = newContext(
        answers: {
          'GET /Users/Me': {'Id': theirId, 'Name': 'renamed', 'Policy': <String, Object?>{}},
        },
      );
      server.answers['POST /api/v1/auth/jellyfin'] = server.answers[authenticate];
      sut.start();
      await profile.load();

      await sut.connect(beside, password: 'secret');

      expect(server.to('/api/v1/auth/jellyfin').single.body, containsPair('username', 'renamed'));
      expect(server.to('/QuickConnect/Enabled'), isEmpty);
      expect(sut.state.value, SeerrState.on);
    });

    for (final (reason, answers, refusal) in [
      ('Quick Connect is off', {'GET /QuickConnect/Enabled': false}, Refusal.quickConnectOff),
      ('it is too old for Quick Connect', {initiate: recorded('initiate-2.7.3')}, Refusal.quickConnectUnknown),
      ('it belongs to another server', {'POST /QuickConnect/Authorize': 404}, Refusal.otherServer),
      (
        'it lets nobody in',
        {
          authenticate: const ApiResponse(403, {'message': 'No'}),
        },
        Refusal.noAccount,
      ),
    ]) {
      test('keeps nothing when $reason', () async {
        final (server: _, :sut, store: _, :kept, profile: _) = newContext(answers: answers);
        sut.start();

        await expectLater(sut.connect(beside), refuses(refusal));

        expect(kept.values, isEmpty);
        expect(sut.state.value, SeerrState.off);
      });
    }

    test('as somebody else ends that at once', () async {
      final (:server, :sut, store: _, :kept, profile: _) = newContext();
      server.me = {...server.me, 'jellyfinUserId': 'someone'};
      sut.start();

      await expectLater(sut.connect(beside), refuses(Refusal.otherServer));

      expect(server.asked.last, 'POST /auth/logout');
      expect(kept.values, isEmpty);
    });

    test('knows them with dashes too', () async {
      final (:server, :sut, store: _, kept: _, profile: _) = newContext();
      server.me = {...server.me, 'jellyfinUserId': 'E78A92F5-3B2B-433E-A269-9C3788D98911'};
      sut.start();

      await sut.connect(beside);

      expect(sut.state.value, SeerrState.on);
    });

    test('keeps nothing of someone who was removed meanwhile', () async {
      var isThere = true;
      final (:server, :sut, store: _, :kept, profile: _) = newContext(isKnown: () => isThere);
      server.answers['POST /QuickConnect/Authorize'] = (ApiRequest _) {
        isThere = false;
        return true;
      };
      sut.start();

      await expectLater(sut.connect(beside), throwsA(isA<SeerrRefused>()));

      expect(kept.values, isEmpty);
      expect(server.asked.last, 'POST /auth/logout');
    });

    test('does not bring back someone who left meanwhile', () async {
      final (:server, :sut, :store, kept: _, :profile) = newContext(address: beside);
      final held = Completer<Object?>();
      server.answers['POST /QuickConnect/Authorize'] = held;
      sut.start();
      await profile.load();
      await pumpEventQueue();

      await sut.disconnect();
      held.complete(true);
      await pumpEventQueue();

      expect(sut.state.value, SeerrState.off);
      expect(store.isOff(newAccount().id), isTrue);
    });
  });

  group('looking for it', () {
    test('asks on the host of the server, and on the one it names itself', () async {
      final (:server, :sut, store: _, kept: _, profile: _) = newContext();

      final found = await sut.find();

      expect(found!.baseUrl, beside);
      expect(
        server.to('/api/v1/settings/public').map((request) => request.uri.origin),
        unorderedEquals(['http://home:5055', 'https://home:5055', 'http://10.0.0.5:5055', 'https://10.0.0.5:5055']),
      );
    });

    test('finds nothing where nothing is', () async {
      final (server: _, :sut, store: _, kept: _, profile: _) = newContext(
        answers: {'GET /api/v1/settings/public': 404, 'GET /System/Info/Public': 503},
      );

      expect(await sut.find(), isNull);
    });

    test('at an address someone typed adds the port', () async {
      final (:server, :sut, store: _, kept: _, profile: _) = newContext();

      final found = await sut.look('nas');

      expect(found.baseUrl, Uri.parse('http://nas:5055'));
      expect(server.requests.map((request) => request.uri.port), [5055, 80, 443]);
    });

    test('says when that is no address', () async {
      final (server: _, :sut, store: _, kept: _, profile: _) = newContext();

      await expectLater(sut.look('not an address'), refuses(Refusal.invalidAddress));
    });

    test('says what says most', () async {
      final (:server, :sut, store: _, kept: _, profile: _) = newContext();
      for (final (answer, refusal) in [
        (const ServerUnreachable('silent'), Refusal.unreachable),
        (404, Refusal.notSeerr),
        (const CertificateNotTrusted('nas'), Refusal.notTrusted),
        (const CertificateNotTrusted('nas', isClockUnset: true), Refusal.clockUnset),
        (const {'initialized': true, 'mediaServerType': 1}, Refusal.otherKind),
        (const {'initialized': false}, Refusal.notSetUp),
      ]) {
        // The last one says nothing, which must not hide what the ones before said.
        server.answers['GET /api/v1/settings/public'] = (ApiRequest request) =>
            request.uri.isScheme('https') || answer is Exception && request.uri.port != 5055
            ? const ApiResponse(503)
            : answer is int
            ? ApiResponse(answer)
            : answer is Exception
            ? throw answer
            : answer;

        await expectLater(sut.look('nas'), refuses(refusal));
      }
    });
  });

  group('an address that is silent', () {
    test('is looked for beside the server, once', () async {
      final (:server, :sut, :store, kept: _, profile: _) = newContext(address: elsewhere, cookie: 'one');
      server.answers['GET /api/v1/request/count'] = server.forThem({'pending': 3});
      server.answers['GET /api/v1/settings/public'] = (ApiRequest request) => request.uri.host == elsewhere.host
          ? throw const ServerUnreachable('silent')
          : recordedBody('settings-public');
      sut.start();

      expect(await sut.run((service) => service.countWaiting()), 3);

      expect(store.addressOf('s1'), beside);
      final withOldSession = server.requests.where((request) => request.headers['Cookie'] == 'connect.sid=one');
      expect(withOldSession.map((request) => request.uri.host), everyElement(elsewhere.host));
    });

    test('is away when nothing is there either', () async {
      final (:server, :sut, :store, kept: _, profile: _) = newContext(
        address: beside,
        cookie: 'one',
        answers: {'GET /api/v1/settings/public': const ServerUnreachable('silent')},
      );
      sut.start();

      await expectLater(sut.run((service) => service.countWaiting()), throwsA(isA<SeerrUnreachable>()));
      await expectLater(sut.run((service) => service.countWaiting()), throwsA(isA<SeerrUnreachable>()));

      expect(server.to('/System/Info/Public'), hasLength(1));
      expect(sut.state.value, SeerrState.on);
      expect(store.cookieOf(newAccount().id, url: beside), 'one');
    });

    test('is not followed to where the server only says it is', () async {
      final (:server, :sut, :store, kept: _, profile: _) = newContext(address: beside, cookie: 'one');
      server.answers['GET /api/v1/settings/public'] = (ApiRequest request) =>
          request.uri.host == '10.0.0.5' ? recordedBody('settings-public') : throw const ServerUnreachable('silent');
      sut.start();

      await expectLater(sut.run((service) => service.countWaiting()), throwsA(isA<SeerrUnreachable>()));

      expect(store.addressOf('s1'), beside);
      expect(server.to('/QuickConnect/Authorize'), isEmpty);
    });
  });

  test('an address that sends elsewhere is followed only beside the server', () async {
    for (final (target, state) in [
      ('https://home/api/v1/settings/public', SeerrState.on),
      ('https://requests.example.org/api/v1/settings/public', SeerrState.signedOut),
    ]) {
      final (:server, :sut, :store, kept: _, profile: _) = newContext(
        address: beside,
        cookie: 'one',
        answers: {'GET /api/v1/settings/public': ApiResponse(200, recordedBody('settings-public'), Uri.parse(target))},
      );
      server.answers['GET /api/v1/request/count'] = server.forThem({'pending': 3});
      sut.start();

      await sut.run((service) => service.countWaiting()).then<void>((_) {}, onError: (_) {});

      expect(sut.state.value, state);
      expect('${store.addressOf('s1')}', target.replaceFirst('/api/v1/settings/public', ''));
    }
  });

  group('an age limit', () {
    for (final (policy, hasLimit) in [
      (const <String, Object?>{}, false),
      (const {'BlockedTags': <String>[], 'AllowedTags': <String>[], 'BlockUnratedItems': <String>[]}, false),
      (const {'IsAdministrator': true, 'MaxParentalRating': 12}, true),
      (
        const {
          'BlockedTags': ['horror'],
        },
        true,
      ),
      (
        const {
          'AllowedTags': ['children'],
        },
        true,
      ),
      (
        const {
          'BlockUnratedItems': ['Movie'],
        },
        true,
      ),
    ]) {
      test('${hasLimit ? 'is' : 'is not'} in $policy', () async {
        final (:server, sut: _, store: _, kept: _, :profile) = newContext();
        server.answers['GET /Users/Me'] = {'Id': theirId, 'Policy': policy};
        expect(profile.hasAgeLimit, isNull);

        await profile.load();

        expect(profile.hasAgeLimit, hasLimit);
      });
    }

    test('ends it, also when it comes later', () async {
      final (:server, :sut, :store, :kept, :profile) = newContext(address: beside, cookie: 'one');
      sut.start();
      await profile.load();
      expect(sut.state.value, SeerrState.on);

      limit(server);
      await profile.reload();
      await pumpEventQueue();

      expect(sut.state.value, SeerrState.ageLimited);
      expect(store.hasSession(newAccount().id), isFalse);
      expect(kept.values.keys, ['requests/s1']);
      expect(server.asked, ['POST /auth/logout']);
      await expectLater(sut.run((service) => service.countWaiting()), refuses(Refusal.notAllowed));
    });

    test('that is taken away lets them in again', () async {
      final (:server, :sut, store: _, kept: _, :profile) = newContext(address: beside);
      final free = server.answers['GET /Users/Me'];
      limit(server);
      sut.start();
      await profile.load();
      expect(sut.state.value, SeerrState.ageLimited);
      expect(server.asked, isEmpty);

      server.answers['GET /Users/Me'] = free;
      await profile.reload();
      await pumpEventQueue();

      expect(sut.state.value, SeerrState.on);
    });

    test('nobody knows about shows nothing, and is asked about again', () async {
      final (:server, :sut, store: _, kept: _, profile: _) = newContext(address: beside, cookie: 'one');
      final person = server.answers['GET /Users/Me'];
      server.answers['GET /Users/Me'] = const ServerUnreachable('silent');
      server.answers['GET /api/v1/request/count'] = server.forThem({'pending': 3});
      sut.start();

      await expectLater(
        sut.run((service) => service.countWaiting()),
        throwsA(isA<ServerUnreachable>().having((error) => error is SeerrUnreachable, 'is about Seerr', isFalse)),
      );
      expect(server.asked, isEmpty);

      server.answers['GET /Users/Me'] = person;
      expect(await sut.run((service) => service.countWaiting()), 3);
    });

    test('keeps them from being known there', () async {
      final (:server, :sut, store: _, kept: _, profile: _) = newContext();
      limit(server);

      await expectLater(sut.connect(beside), refuses(Refusal.notAllowed));

      expect(server.asked, isEmpty);
    });

    test('that comes while signing in keeps nothing', () async {
      final (:server, :sut, store: _, :kept, :profile) = newContext();
      sut.start();
      await profile.load();
      server.answers['POST /QuickConnect/Authorize'] = (ApiRequest _) {
        limit(server);
        unawaited(profile.reload());
        return true;
      };

      await expectLater(sut.connect(beside), refuses(Refusal.notAllowed));

      expect(kept.values, isEmpty);
      expect(sut.state.value, SeerrState.ageLimited);
    });
  });

  group('leaving', () {
    test('for oneself keeps the address for the others', () async {
      final (:server, :sut, :store, kept: _, profile: _) = newContext(address: beside, cookie: 'one');
      sut.start();

      await sut.disconnect();
      await pumpEventQueue();

      expect(sut.state.value, SeerrState.off);
      expect(store.addressOf('s1'), beside);
      expect(store.isOff(newAccount().id), isTrue);
      expect(server.to('/api/v1/auth/logout').single.headers['Cookie'], 'connect.sid=one');
    });

    test('for everyone leaves nothing', () async {
      final (:server, :sut, :store, :kept, profile: _) = newContext(address: beside, cookie: 'one');
      final other = newAccount(userId: 'u2');
      await store.setCookie(other.id, 'two', url: beside);
      sut.start();

      await sut.disconnectAll([newAccount(), other]);
      await pumpEventQueue();

      expect(kept.values, isEmpty);
      expect(sut.state.value, SeerrState.off);
      expect(server.to('/api/v1/auth/logout').map((request) => request.headers['Cookie']), [
        'connect.sid=one',
        'connect.sid=two',
      ]);
    });

    test('for everyone keeps that somebody else did not want it', () async {
      final (server: first, sut: ben, :store, :kept, profile: _) = newContext(address: beside, cookie: 'one');
      final anna = newAccount(userId: 'u2');
      await store.forget(anna.id, isOff: true);
      ben.start();

      await ben.disconnectAll([newAccount(), anna]);

      expect(kept.values.keys, ['${anna.id}/requests']);
      expect((store.isOff(newAccount().id), store.isOff(anna.id)), (false, true));
      expect(first.to('/api/v1/auth/logout'), hasLength(1));
    });

    test('works when the service is away', () async {
      final (server: _, :sut, store: _, :kept, profile: _) = newContext(
        address: beside,
        cookie: 'one',
        answers: {'POST /api/v1/auth/logout': const ServerUnreachable('silent')},
      );
      sut.start();

      await sut.disconnectAll([newAccount()]);
      await pumpEventQueue();

      expect(kept.values, isEmpty);
    });
  });

  test('what was stored before is read as it was', () {
    final kept = MemoryStore({
      'accounts': jsonEncode([
        {...newAccount().toJson(), 'baseUrl': 'http://home:8096'},
      ]),
      'active_account': newAccount().id,
    });

    expect(AccountStore(kept).active.value?.token, 'token');
    expect(RequestsStore(kept).addressOf('s1'), isNull);
  });
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

const _info = {'Id': 's1', 'ServerName': 'Home', 'Version': '12.4.0', 'StartupWizardCompleted': true};

final _home = Uri.parse('http://server');

Account newAccount({String userId = 'u1', String token = 't1'}) =>
    Account(serverId: 's1', serverName: 'Home', userId: userId, userName: 'Zed', token: token);

/// Nothing fits on this TV any more.
class _FullStore extends MemoryStore {
  @override
  Future<void> write(String key, String? value) async => throw const FileSystemException('No space left');
}

Matcher failsWith(ConnectFailure failure) =>
    throwsA(isA<ConnectException>().having((error) => error.failure, 'failure', failure));

/// Servers that answer when the network is asked.
class _Nearby implements ServerDiscovery {
  const _Nearby(this.servers);

  final List<(String id, String address)> servers;

  @override
  Stream<DiscoveredServer> search() => Stream.fromIterable([
    for (final (id, address) in servers) DiscoveredServer(id: id, name: 'Home', address: address),
  ]);
}

void main() {
  group('addressCandidates', () {
    final cases = jsonDecode(File('../../conformance/address_candidates.json').readAsStringSync()) as List<Object?>;
    for (final entry in cases.cast<Map<String, Object?>>()) {
      test('expands "${entry['input']}"', () {
        expect(addressCandidates(entry['input']! as String).map((uri) => '$uri'), entry['expected']);
      });
    }

    for (final (input, expected) in [
      ('nas', ['http://nas:5055', 'http://nas', 'https://nas']),
      ('ask.example.com', ['https://ask.example.com', 'http://ask.example.com:5055', 'http://ask.example.com']),
      ('http://nas', ['http://nas', 'http://nas:5055']),
      ('nas:8096', ['http://nas:8096', 'https://nas:8096']),
    ]) {
      test('expands "$input" for a server with another port', () {
        expect(addressCandidates(input, port: 5055).map((uri) => '$uri'), expected);
      });
    }
  });

  group('ServerConnector', () {
    Future<ServerInfo> connect(Map<String, Object?> answers, [String input = 'jelly.example.com']) =>
        ServerConnector(FakeServer(answers), MemoryLogger()).connect(input);

    test('prefers the earlier candidate when several answer', () async {
      final info = await connect({
        'GET https://jelly.example.com/System/Info/Public': _info,
        'GET http://jelly.example.com:8096/System/Info/Public': _info,
      });

      expect('${info.baseUrl}', 'https://jelly.example.com');
    });

    test('falls back when the first candidate is another website', () async {
      final info = await connect({
        'GET https://jelly.example.com/System/Info/Public': 404,
        'GET http://jelly.example.com:8096/System/Info/Public': _info,
      });

      expect('${info.baseUrl}', 'http://jelly.example.com:8096');
    });

    test('is not confused by a website with similar facts', () async {
      final info = await connect({
        'GET https://jelly.example.com/System/Info/Public': {'Id': 7, 'Version': 12, 'StartupWizardCompleted': 'yes'},
        'GET http://jelly.example.com:8096/System/Info/Public': _info,
      });

      expect('${info.baseUrl}', 'http://jelly.example.com:8096');
    });

    test('keeps the address it was redirected to', () async {
      final landed = Uri.parse('https://jelly.example.com/media/System/Info/Public');
      final info = await connect({
        'GET http://jelly.example.com/System/Info/Public': ApiResponse(200, _info, landed),
      }, 'http://jelly.example.com');

      expect('${info.baseUrl}', 'https://jelly.example.com/media');
    });

    for (final (input, host) in [
      ('films.example.org', 'films.example.org'),
      ('192.168.1.23', '192.168.1.23'),
      ('nas', 'nas'),
    ]) {
      test('writes down that $input did not answer everywhere, and not where that is', () async {
        final logger = MemoryLogger();
        final server = FakeServer({
          'GET http://$host:8096/System/Info/Public': _info,
          for (final scheme in ['http', 'https'])
            'GET $scheme://$host/System/Info/Public': ServerUnreachable(
              'Connection refused, address = $host, port = 1',
            ),
        });

        await ServerConnector(server, logger).connect(input);
        await pumpEventQueue();

        expect(logger.notes, contains(startsWith('No answer from http://server/System/Info/Public: ')));
        expect(logger.notes.join(), isNot(contains(host)));
      });
    }

    test('says why it failed', () {
      expect(connect(const {}, 'not an address'), failsWith(ConnectFailure.invalidAddress));
      expect(connect({'GET /System/Info/Public': const ServerUnreachable('')}), failsWith(ConnectFailure.unreachable));
      expect(connect(const {}), failsWith(ConnectFailure.notJellyfin));
      expect(
        connect({
          'GET /System/Info/Public': {..._info, 'Version': '10.10.7'},
        }),
        failsWith(ConnectFailure.tooOld),
      );
      expect(
        connect({
          'GET /System/Info/Public': {..._info, 'StartupWizardCompleted': false},
        }),
        failsWith(ConnectFailure.notSetUp),
      );
    });

    test('says when only the certificate is wrong, and still finds the server without one', () async {
      const answers = {
        'GET https://jelly.example.com/System/Info/Public': CertificateNotTrusted(''),
        'GET http://jelly.example.com:8096/System/Info/Public': ServerUnreachable(''),
      };

      await expectLater(connect(answers), failsWith(ConnectFailure.notTrusted));
      await expectLater(
        connect(const {
          'GET https://jelly.example.com/System/Info/Public': CertificateNotTrusted('', isClockUnset: true),
          'GET http://jelly.example.com:8096/System/Info/Public': ServerUnreachable(''),
        }),
        failsWith(ConnectFailure.clockUnset),
      );
      final info = await connect({...answers, 'GET http://jelly.example.com:8096/System/Info/Public': _info});
      expect('${info.baseUrl}', 'http://jelly.example.com:8096');
    });

    test('says what is wrong with the server rather than with the website next to it', () {
      final result = connect({
        'GET http://nas:8096/System/Info/Public': {..._info, 'Version': '10.10.7'},
        'GET http://nas/System/Info/Public': 404,
      }, 'nas');

      expect(result, failsWith(ConnectFailure.tooOld));
    });

    for (final (state, answers) in [
      ('answers nothing yet', const {'GET /System/Info/Public': 503}),
      (
        'does not know yet that it was set up long ago',
        const {
          'GET /System/Info/Public': {
            'id': 's1',
            'serverName': 'nas',
            'version': '12.4.0',
            'startupWizardCompleted': false,
          },
        },
      ),
    ]) {
      test('waits for a server that is starting and $state', () {
        expect(connect(answers), failsWith(ConnectFailure.notReady));
      });
    }
  });

  group('checking an address', () {
    Future<ServerUnreachable?> check(Object? answer) =>
        ServerConnector(FakeServer({'GET /System/Info/Public': answer}), MemoryLogger()).check(_home, id: 's1');

    test('finds the server', () async => expect(await check(_info), isNull));

    for (final (what, answer) in [
      ('another server', {..._info, 'Id': 's2'}),
      ('something else', 404),
      ('nothing', const ServerUnreachable('')),
      ('a server that is still starting', 503),
      // What is not a question is not passed on from there.
      ('the way to another address', ApiResponse(200, _info, Uri.parse('https://server/System/Info/Public'))),
    ]) {
      test('does not take $what for it', () async => expect(await check(answer), isNotNull));
    }

    test('says when it is the certificate', () async {
      final failure = await check(const CertificateNotTrusted('', isClockUnset: true));

      expect(failure, isA<CertificateNotTrusted>().having((error) => error.isClockUnset, 'isClockUnset', isTrue));
      expect(await check(const CertificateNotTrusted('')), isA<CertificateNotTrusted>());
    });
  });

  group('findMovedServer', () {
    Future<ServerInfo?> find(List<(String, String)> nearby, Map<String, Object?> answers) => findMovedServer(
      's1',
      known: [_home],
      discovery: _Nearby(nearby),
      connector: ServerConnector(FakeServer(answers), MemoryLogger()),
    );

    test('finds the same server at another address', () async {
      final found = await find(
        [('s2', 'http://10.0.0.2'), ('s1', 'http://10.0.0.3'), ('s1', 'http://10.0.0.4')],
        {
          'GET http://10.0.0.3/System/Info/Public': const ServerUnreachable(''),
          'GET http://10.0.0.4/System/Info/Public': _info,
        },
      );

      expect('${found?.baseUrl}', 'http://10.0.0.4');
    });

    for (final (reason, address, id) in [
      ('is where it was', 'http://server', 's1'),
      ('is another one after all', 'http://10.0.0.4', 's2'),
    ]) {
      test('finds nothing when the server $reason', () async {
        final answers = {
          'GET $address/System/Info/Public': {..._info, 'Id': id},
        };

        expect(await find([('s1', address)], answers), isNull);
      });
    }
  });

  group('AccountStore', () {
    test('restores the active account after a restart', () async {
      final store = MemoryStore();
      await AccountStore(store).signIn(newAccount(), address: _home);

      expect(AccountStore(store).active.value?.token, 't1');
    });

    test('replaces the revoked token when the same person signs in again', () async {
      final sut = AccountStore(MemoryStore());
      await sut.signIn(newAccount(), address: _home);
      await sut.signIn(newAccount(token: 't2'), address: _home);

      expect(sut.all.value.single.token, 't2');
    });

    test('has nobody active after the active account is removed', () async {
      final sut = AccountStore(MemoryStore());
      await sut.signIn(newAccount(), address: _home);
      await sut.signIn(newAccount(userId: 'u2'), address: _home);
      await sut.remove(sut.active.value!);

      expect(sut.active.value, isNull);
      expect(sut.all.value.single.userId, 'u1');
    });

    test('forgets the choices of whoever is removed, and nobody else', () async {
      final store = MemoryStore();
      final sut = AccountStore(store);
      for (final id in ['u1', 'u10']) {
        await sut.signIn(newAccount(userId: id), address: _home);
        PersonPreferences(store, 's1/$id').rememberSearch('gifts');
      }

      await sut.expire('t1');
      expect(PersonPreferences(store, 's1/u1').searches.value, ['gifts'], reason: 'they may sign in again');
      await sut.remove(sut.all.value.first);

      expect(PersonPreferences(store, 's1/u1').searches.value, isEmpty);
      expect(PersonPreferences(store, 's1/u10').searches.value, ['gifts']);
    });

    test('starts empty when the stored data is damaged', () {
      expect(AccountStore(MemoryStore({'accounts': '[{"serverId":'})).all.value, isEmpty);
    });

    group('at the start', () {
      Future<MemoryStore> newStore(List<Account> accounts) async {
        final store = MemoryStore();
        for (final account in accounts) {
          await AccountStore(store).signIn(account, address: _home);
        }
        return store;
      }

      test('asks who is watching when several people use this device', () async {
        final store = await newStore([newAccount(), newAccount(userId: 'u2')]);

        final sut = AccountStore(store, isAskingWho: () => true);

        expect(sut.active.value, isNull);
        expect(sut.last?.userId, 'u2');
      });

      test('goes on with the only person, or with the last one when told not to ask', () async {
        final one = await newStore([newAccount()]);
        final two = await newStore([newAccount(), newAccount(userId: 'u2')]);

        expect(AccountStore(one, isAskingWho: () => true).active.value?.userId, 'u1');
        expect(AccountStore(two).active.value?.userId, 'u2');
      });

      test('never walks into a profile with a PIN', () async {
        final store = await newStore([newAccount()]);
        final first = AccountStore(store);
        await first.update(first.last!, (account) => account.copyWith(pin: () => '1234'));

        expect(AccountStore(store).active.value, isNull);
      });

      test('asks when the server has ended the sign-in', () async {
        final store = await newStore([newAccount()]);
        await AccountStore(store).expire('t1');

        final sut = AccountStore(store);

        expect(sut.active.value, isNull);
        expect(sut.last?.isSignedOut, isTrue);
      });

      test('goes on with the one who is left when the last one was removed', () async {
        final store = await newStore([newAccount(), newAccount(userId: 'u2')]);
        final first = AccountStore(store);
        await first.remove(first.last!);

        expect(AccountStore(store, isAskingWho: () => true).active.value?.userId, 'u1');
      });
    });

    group('when someone comes back', () {
      const moment = Duration(seconds: 30);
      const locked = Duration(minutes: 1);
      const visit = Duration(minutes: 10);

      for (final (who, people, pin, absence, away, isAsked) in [
        ('goes on with the only person, however long it was', 1, null, Absence.outOfSight, visit * 100, false),
        ('goes on with one of several after a while', 2, null, Absence.outOfSight, visit - moment, false),
        ('asks who is watching after a longer while', 2, null, Absence.outOfSight, visit, true),
        ('does not ask that when the app stayed in view', 2, null, Absence.idle, visit * 100, false),
        ('goes on with someone with a PIN after a moment', 1, '1234', Absence.outOfSight, moment, false),
        ('asks for a PIN after a while', 1, '1234', Absence.outOfSight, locked, true),
        ('goes on with someone with a PIN who sat there for a while', 1, '1234', Absence.idle, visit - moment, false),
        ('asks for a PIN also when the app stayed in view', 1, '1234', Absence.idle, visit, true),
      ]) {
        test(who, () async {
          var now = DateTime(2026, 12, 22, 20);
          final sut = AccountStore(MemoryStore(), isAskingWho: () => true, now: () => now);
          for (var i = 1; i <= people; i++) {
            await sut.signIn(newAccount(userId: 'u$i'), address: _home);
          }
          await sut.update(sut.active.value!, (known) => known.copyWith(pin: () => pin));

          sut.leave(absence);
          now = now.add(away);

          expect(sut.comeBack(absence), isAsked);
          expect(sut.active.value, isAsked ? isNull : isNotNull);
        });
      }

      const second = Duration(seconds: 1);
      for (final (who, people, pin, start, away, isAsked) in [
        ('goes on with someone with a PIN after a trailer', 1, '1234', Duration.zero, errandLimit - second, false),
        ('goes on with one of several after a trailer', 2, null, Duration.zero, errandLimit - second, false),
        ('asks for a PIN after longer than a trailer', 1, '1234', Duration.zero, errandLimit, true),
        ('asks for a PIN after going elsewhere without a trailer', 1, '1234', errandStartLimit, locked, true),
      ]) {
        test(who, () async {
          var now = DateTime(2026, 12, 22, 20);
          final sut = AccountStore(MemoryStore(), isAskingWho: () => true, now: () => now);
          for (var i = 1; i <= people; i++) {
            await sut.signIn(newAccount(userId: 'u$i'), address: _home);
          }
          await sut.update(sut.active.value!, (known) => known.copyWith(pin: () => pin));

          sut
            ..leave(Absence.idle)
            ..sendAway();
          now = now.add(start);
          sut.leave(Absence.outOfSight);
          now = now.add(away);

          expect(sut.comeBack(Absence.outOfSight), isAsked);
          expect(sut.comeBack(Absence.idle), isFalse, reason: 'coming back is a sign of life');
        });
      }

      test('does not take the next absence for another trailer', () async {
        var now = DateTime(2026, 12, 22, 20);
        final sut = AccountStore(MemoryStore(), now: () => now);
        await sut.signIn(newAccount(), address: _home);
        await sut.update(sut.active.value!, (known) => known.copyWith(pin: () => '1234'));
        sut
          ..sendAway()
          ..leave(Absence.outOfSight)
          ..comeBack(Absence.outOfSight)
          ..leave(Absence.outOfSight);
        now = now.add(locked);

        expect(sut.comeBack(Absence.outOfSight), isTrue);
      });

      for (final (who, goAway) in <(String, void Function(AccountStore sut))>[
        (
          'asks for a PIN after a trailer that did not open',
          (sut) => sut
            ..sendAway()
            ..keepHere()
            ..leave(Absence.outOfSight),
        ),
        (
          'asks for a PIN also when they left before that was known',
          (sut) => sut
            ..sendAway()
            ..leave(Absence.outOfSight)
            ..keepHere(),
        ),
      ]) {
        test(who, () async {
          var now = DateTime(2026, 12, 22, 20);
          final sut = AccountStore(MemoryStore(), now: () => now);
          await sut.signIn(newAccount(), address: _home);
          await sut.update(sut.active.value!, (known) => known.copyWith(pin: () => '1234'));

          goAway(sut);
          now = now.add(locked);

          expect(sut.comeBack(Absence.outOfSight), isTrue);
        });
      }

      const hour = Duration(hours: 1);
      for (final (who, untouched, sincePlayed, isAsked) in [
        ('goes on right after a film', hour * 2, moment, false),
        ('asks for a PIN when nothing has played for a while either', hour * 2, visit, true),
        ('asks for a PIN when the last of many episodes has just ended', hour * 4, Duration.zero, true),
      ]) {
        test(who, () async {
          var now = DateTime(2026, 12, 22, 20);
          final sut = AccountStore(MemoryStore(), now: () => now);
          await sut.signIn(newAccount(), address: _home);
          await sut.update(sut.active.value!, (known) => known.copyWith(pin: () => '1234'));
          sut.leave(Absence.idle);
          now = now.add(untouched - sincePlayed);
          sut.notePlayed();
          now = now.add(sincePlayed);

          expect(sut.comeBack(Absence.idle), isAsked);
        });
      }

      test('takes them for having been there while something played', () async {
        var now = DateTime(2026, 12, 22, 20);
        final sut = AccountStore(MemoryStore(), now: () => now);
        await sut.signIn(newAccount(), address: _home);
        await sut.update(sut.active.value!, (known) => known.copyWith(pin: () => '1234'));
        sut.leave(Absence.idle);
        now = now.add(const Duration(hours: 3));

        expect(sut.comeBack(Absence.idle, isPlaying: true), isFalse);
      });

      test('asks for a PIN in the morning when the music went on all night', () async {
        var now = DateTime(2026, 12, 22, 23);
        final sut = AccountStore(MemoryStore(), now: () => now);
        await sut.signIn(newAccount(), address: _home);
        await sut.update(sut.active.value!, (known) => known.copyWith(pin: () => '1234'));
        sut.leave(Absence.idle);
        now = now.add(const Duration(hours: 9));

        expect(sut.comeBack(Absence.idle, isPlaying: true), isTrue);
        expect(sut.active.value, isNull);
      });
    });

    group('on a device that is carried', () {
      const moment = Duration(seconds: 30);
      const locked = lockedReturnLimit;
      const visit = visitLimit;
      const who = WatcherQuestion.who;
      const pin = WatcherQuestion.pin;
      var now = DateTime(2026, 12, 24, 8);

      /// The last of [people] has a PIN when [hasPin].
      Future<MemoryStore> newStore({int people = 1, bool hasPin = false, bool isPinAlwaysAsked = false}) async {
        final store = MemoryStore();
        final accounts = AccountStore(store);
        for (var i = 1; i <= people; i++) {
          await accounts.signIn(newAccount(userId: 'u$i'), address: _home);
        }
        await accounts.update(
          accounts.active.value!,
          (known) => known.copyWith(pin: () => hasPin ? '1234' : null, isPinAlwaysAsked: isPinAlwaysAsked),
        );
        return store;
      }

      AccountStore open(MemoryStore store, {bool isAskingWho = false}) =>
          AccountStore(store, use: DeviceUse.carried, isAskingWho: () => isAskingWho, now: () => now);

      for (final (:people, :hasPin, :always, :asksWho, :atStart, :after) in [
        // Without a word from anybody nothing is asked, whoever is here.
        (people: 1, hasPin: false, always: false, asksWho: false, atStart: null, after: {visit * 100: null}),
        (people: 1, hasPin: true, always: false, asksWho: false, atStart: null, after: {visit * 100: null}),
        (people: 3, hasPin: true, always: false, asksWho: false, atStart: null, after: {visit * 100: null}),
        // Always the PIN.
        (
          people: 1,
          hasPin: true,
          always: true,
          asksWho: false,
          atStart: pin,
          after: {moment: null, locked: pin, visit * 100: pin},
        ),
        (people: 1, hasPin: false, always: true, asksWho: false, atStart: null, after: {visit * 100: null}),
        // Always who it is. For one person that is no question.
        (
          people: 2,
          hasPin: false,
          always: false,
          asksWho: true,
          atStart: who,
          after: {locked: null, visit - moment: null, visit: who},
        ),
        (people: 1, hasPin: false, always: false, asksWho: true, atStart: null, after: {visit * 100: null}),
        (people: 2, hasPin: true, always: false, asksWho: true, atStart: who, after: {locked: null, visit: who}),
        // Both of them, one after the other.
        (
          people: 2,
          hasPin: true,
          always: true,
          asksWho: true,
          atStart: who,
          after: {moment: null, locked: pin, visit: who},
        ),
        (people: 1, hasPin: true, always: true, asksWho: true, atStart: pin, after: {locked: pin, visit: pin}),
      ]) {
        final settings = [if (hasPin) 'a PIN', if (always) 'always asked for it', if (asksWho) 'always asked who'];
        final name = '$people of them, ${settings.isEmpty ? 'nothing set' : settings.join(', ')}';

        test('$name: the app opens with whoever was last, and asks for ${atStart?.name ?? 'nothing'}', () async {
          final sut = open(
            await newStore(people: people, hasPin: hasPin, isPinAlwaysAsked: always),
            isAskingWho: asksWho,
          );

          expect((sut.active.value?.userId, sut.question.value), ('u$people', atStart));
        });

        for (final MapEntry(key: away, value: asked) in after.entries) {
          test('$name: after ${away.inSeconds} s out of sight it asks for ${asked?.name ?? 'nothing'}', () async {
            final sut = open(
              await newStore(people: people, hasPin: hasPin, isPinAlwaysAsked: always),
              isAskingWho: asksWho,
            );
            final person = sut.active.value;
            await sut.activate(person);
            expect(sut.question.value, isNull);

            sut.leave(Absence.outOfSight);
            now = now.add(away);

            expect(sut.comeBack(Absence.outOfSight), asked != null);
            expect((sut.active.value, sut.question.value), (person, asked), reason: 'what plays goes on for them');
          });
        }
      }

      Future<AccountStore> openStrict() async =>
          open(await newStore(people: 2, hasPin: true, isPinAlwaysAsked: true), isAskingWho: true);

      test('nobody has to touch it to stay who they are', () async {
        final sut = await openStrict();
        await sut.activate(sut.active.value);
        sut.leave(Absence.idle);
        now = now.add(visit * 100);

        expect(sut.comeBack(Absence.idle), isFalse);
        expect(sut.question.value, isNull);
      });

      test('a trailer, or a page of the system, is no time away', () async {
        final sut = await openStrict();
        await sut.activate(sut.active.value);
        sut
          ..sendAway()
          ..leave(Absence.outOfSight);
        now = now.add(errandLimit - moment);

        expect(sut.comeBack(Absence.outOfSight), isFalse);
        expect(sut.question.value, isNull);
      });

      test('a question that nobody has answered stays, and never becomes a smaller one', () async {
        final sut = await openStrict();
        expect(sut.question.value, who);

        for (final away in [moment, locked]) {
          sut.leave(Absence.outOfSight);
          now = now.add(away);
          sut.comeBack(Absence.outOfSight);
          expect(sut.question.value, who);
        }
      });

      test('the answer can be somebody else', () async {
        final sut = await openStrict();

        await sut.activate(sut.find('s1/u1'));

        expect((sut.active.value?.userId, sut.question.value), ('u1', null));
      });

      test('there is no question left once nobody is signed in any more', () async {
        final sut = await openStrict();

        await sut.expire('t1');

        expect((sut.active.value, sut.question.value), (null, null));
      });

      test('someone who was signed out by the server has to sign in, as everywhere', () async {
        final store = await newStore();
        await AccountStore(store).expire('t1');

        expect(open(store).active.value, isNull);
      });

      test('keeps the wish for the PIN through another sign-in without a password', () async {
        final sut = await openStrict();

        await sut.signIn(
          newAccount(userId: 'u2', token: 't2'),
          address: _home,
        );

        expect(sut.find('s1/u2')?.isPinAlwaysAsked, isTrue);
        expect(sut.active.value, isNull, reason: 'that is a change to them, which takes the PIN');
      });

      test('a new start is no way around the PIN after a sign-in without a password', () async {
        final store = await newStore(people: 2, hasPin: true);
        final sut = open(store);
        await sut.activate(sut.find('s1/u1'));
        await sut.signIn(
          newAccount(userId: 'u2', token: 't2'),
          address: _home,
        );
        expect((sut.active.value, sut.last?.userId), (null, 'u2'));

        final next = open(store);

        expect((next.active.value, next.last), (null, null), reason: 'everyone is shown, as before');
      });

      test('a new start is no way around the PIN of the only person, once the server had signed them out', () async {
        final store = await newStore(hasPin: true);
        final sut = open(store);
        await sut.expire('t1');
        await sut.signIn(newAccount(token: 't2'), address: _home);
        expect(sut.active.value, isNull);

        final next = open(store);

        expect((next.active.value?.token, next.question.value), ('t2', pin));
      });

      test('whoever is left when the last one is removed was not there, so their PIN is asked for', () async {
        final store = await newStore(people: 2, hasPin: true);
        final sut = open(store);
        await sut.activate(sut.find('s1/u1'));
        await sut.remove(sut.active.value!);

        final next = open(store);
        expect((next.active.value?.userId, next.question.value), ('u2', pin));
        await next.activate(next.active.value);

        expect(open(store).question.value, isNull, reason: 'now they were');
      });

      test('whoever was here goes on behind a question, and whoever never was only after it', () async {
        final known = open(await newStore(hasPin: true, isPinAlwaysAsked: true));
        expect((known.question.value, known.present?.userId), (pin, 'u1'));

        final store = await newStore(people: 2, hasPin: true);
        final before = open(store);
        await before.activate(before.find('s1/u1'));
        await before.remove(before.active.value!);
        final sut = open(store);
        expect((sut.question.value, sut.present), (pin, null));
        final heard = <String?>[];
        sut.question.listen((_) => heard.add(sut.present?.userId));
        await sut.activate(sut.active.value);

        expect(heard, ['u2']);
      });

      test('the only one left who has no PIN is here from then on, also once they have one', () async {
        final store = await newStore(people: 2);
        final before = open(store);
        await before.remove(before.find('s1/u2')!);
        final sut = open(store);
        final person = sut.active.value!;

        await sut.update(person, (known) => known.copyWith(pin: () => '1234'));
        sut.leave(Absence.outOfSight);
        now = now.add(visit);

        expect(sut.comeBack(Absence.outOfSight), isFalse);
        final next = open(store);
        expect((next.question.value, next.present?.userId), (null, 'u1'));
      });

      test('somebody else is here as soon as anybody hears of them', () async {
        final sut = await openStrict();
        final heard = <String?>[];
        sut.active.listen((_) => heard.add(sut.present?.userId));

        await sut.activate(sut.find('s1/u1'));
        await sut.signIn(newAccount(userId: 'u3'), address: _home);

        expect(heard, ['u1', 'u3']);
      });

      test('a PIN that is new is the one that is asked for', () async {
        final sut = open(await newStore());
        await sut.update(sut.active.value!, (known) => known.copyWith(pin: () => '1234', isPinAlwaysAsked: true));
        sut.leave(Absence.outOfSight);
        now = now.add(locked);

        expect(sut.comeBack(Absence.outOfSight), isTrue);
        expect((sut.active.value?.pin, sut.question.value), ('1234', pin));
      });
    });

    test('keeps the place of someone who signs in again, and clears the PIN they forgot', () async {
      final sut = AccountStore(MemoryStore());
      await sut.signIn(newAccount(), address: _home);
      await sut.signIn(newAccount(userId: 'u2'), address: _home);
      await sut.update(sut.all.value.first, (account) => account.copyWith(pin: () => '1234'));

      await sut.signIn(newAccount(token: 't2'), address: _home, isProven: true);

      expect(sut.all.value.map((account) => account.userId), ['u1', 'u2']);
      expect(sut.active.value?.pin, isNull);
    });

    test('still asks for the PIN of someone who signs in without a password', () async {
      final sut = AccountStore(MemoryStore());
      await sut.signIn(newAccount(), address: _home);
      await sut.update(sut.active.value!, (account) => account.copyWith(pin: () => '1234'));
      await sut.signIn(newAccount(userId: 'u2'), address: _home);

      await sut.signIn(newAccount(token: 't2'), address: _home);

      expect(sut.active.value, isNull);
      expect((sut.last?.userId, sut.last?.token, sut.last?.pin), ('u1', 't2', '1234'));
    });

    group('someone the server has signed out', () {
      Future<AccountStore> newSut() async {
        final sut = AccountStore(MemoryStore());
        await sut.signIn(newAccount(), address: _home);
        await sut.update(sut.active.value!, (account) => account.copyWith(pin: () => '1234'));
        await sut.expire('t1');
        return sut;
      }

      test('stays on the list, but cannot go on', () async {
        final sut = await newSut();

        await sut.activate(sut.all.value.single);

        expect(sut.active.value, isNull);
        expect(sut.all.value.single.isSignedOut, isTrue);
      });

      test('gets in with a password and keeps their PIN', () async {
        final sut = await newSut();

        await sut.signIn(newAccount(token: 't2'), address: _home, isProven: true);

        expect((sut.active.value?.token, sut.active.value?.pin), ('t2', '1234'));
      });

      test('still needs their PIN without a password', () async {
        final sut = await newSut();

        await sut.signIn(newAccount(token: 't2'), address: _home);

        expect(sut.active.value, isNull);
        expect((sut.last?.token, sut.last?.pin), ('t2', '1234'));
      });
    });

    test('keeps a newer sign-in when the old one turns out to be over', () async {
      final sut = AccountStore(MemoryStore());
      await sut.signIn(newAccount(), address: _home);
      await sut.signIn(newAccount(token: 't2'), address: _home);

      await sut.expire('t1');

      expect(sut.active.value?.token, 't2');
    });

    test('leaves whoever is watching alone when someone else is signed out', () async {
      final sut = AccountStore(MemoryStore());
      await sut.signIn(newAccount(), address: _home);
      await sut.signIn(
        newAccount(userId: 'u2', token: 't2'),
        address: _home,
      );

      await sut.expire('t1');

      expect(sut.active.value?.userId, 'u2');
      expect(sut.all.value.first.isSignedOut, isTrue);
    });

    test('moves everyone on a server to its new address', () async {
      final store = MemoryStore();
      final sut = AccountStore(store);
      await sut.signIn(newAccount(), address: _home);
      await sut.signIn(
        newAccount(userId: 'u2', token: 't2'),
        address: _home,
      );

      await sut.moveServer(
        ServerInfo(id: 's1', name: 'New home', version: '12.4.0', baseUrl: Uri.parse('http://elsewhere:8096')),
      );

      final next = AccountStore(store);
      expect(sut.active.value?.token, 't2');
      expect(next.all.value.map((account) => account.serverName), ['New home', 'New home']);
      for (final accounts in [sut, next]) {
        expect('${accounts.addressesOf('s1')?.all.value}', '[http://elsewhere:8096]');
      }
    });

    test('does not move people of another server', () async {
      final sut = AccountStore(MemoryStore());
      await sut.signIn(newAccount(), address: _home);

      await sut.moveServer(
        ServerInfo(id: 's2', name: 'Other', version: '12.4.0', baseUrl: Uri.parse('http://elsewhere:8096')),
      );

      expect('${sut.addressesOf('s1')?.all.value}', '[http://server]');
      expect(sut.addressesOf('s2'), isNull);
    });

    group('addresses of a server', () {
      final outside = Uri.parse('https://films.example.org');
      List<Uri>? known(AccountStore sut) => sut.addressesOf('s1')?.all.value;

      test('are the same for everyone here, and still there the next time', () async {
        final store = MemoryStore();
        final sut = AccountStore(store);
        await sut.signIn(newAccount(), address: _home);
        await sut.signIn(newAccount(userId: 'u2'), address: outside);

        expect(known(sut), [_home, outside]);
        expect(known(AccountStore(store)), [_home, outside]);

        sut.addressesOf('s1')!.moveTo(outside);
        expect(known(AccountStore(store)), [outside, _home]);
      });

      test('come from what each person had for themselves before, the last one first', () {
        Map<String, Object> stored(String id, Uri address) => {
          ...newAccount(userId: id).toJson(),
          'baseUrl': '$address',
        };
        final sut = AccountStore(
          MemoryStore({
            'accounts': jsonEncode([stored('u1', _home), stored('u2', outside), stored('u3', _home)]),
            'active_account': 's1/u2',
          }),
        );

        expect(sut.active.value?.userId, 'u2');
        expect(known(sut), [outside, _home]);
      });

      test('stay secure when someone signs in without that', () async {
        final sut = AccountStore(MemoryStore());
        await sut.signIn(newAccount(), address: outside);

        await sut.signIn(
          newAccount(userId: 'u2'),
          address: outside.replace(scheme: 'http'),
        );
        expect(known(sut), [outside]);

        await sut.signIn(
          newAccount(userId: 'u2'),
          address: outside.replace(path: '/media'),
        );
        expect(known(sut), [outside.replace(path: '/media')]);
      });

      test('go with the last person, but not from what is written down for reports', () async {
        final sut = AccountStore(MemoryStore());
        await sut.signIn(newAccount(), address: outside);

        await sut.expire('t1');
        expect(known(sut), [outside]);
        await sut.remove(newAccount());

        expect(known(sut), isNull);
        expect(sut.hosts, {'films.example.org'});
      });

      test('are asked about again when this device may be somewhere else', () async {
        final asked = <String>[];
        final sut = AccountStore(
          MemoryStore(),
          check: (address, {required id}) async {
            asked.add('$id $address');
            return null;
          },
        );
        await sut.signIn(newAccount(), address: _home);
        sut.lookAround();
        expect(asked, isEmpty);

        sut.addressesOf('s1')!.add(outside);
        sut.lookAround();
        expect(asked, ['s1 http://server', 's1 https://films.example.org']);
      });

      test('are asked about at once on another network, but not without one', () async {
        final asked = <Uri>[];
        final network = FakeNetwork();
        final sut = AccountStore(
          MemoryStore(),
          network: network,
          check: (address, {required id}) async {
            asked.add(address);
            return null;
          },
        );
        await sut.signIn(newAccount(), address: _home);
        sut.addressesOf('s1')!.add(outside);

        network.way.value = (kind: NetworkKind.none, id: '');
        expect(asked, isEmpty);
        network.way.value = (kind: NetworkKind.costly, id: 'mobile');

        expect(asked, [_home, outside]);
      });
    });

    test('lets people in and changes between them when nothing can be stored', () async {
      final sut = AccountStore(_FullStore());
      final isFull = throwsA(isA<FileSystemException>());

      await expectLater(sut.signIn(newAccount(), address: _home), isFull);
      expect(sut.active.value?.userId, 'u1');
      await expectLater(sut.signIn(newAccount(userId: 'u2'), address: _home), isFull);
      await expectLater(sut.activate(sut.all.value.first), isFull);
      expect(sut.active.value?.userId, 'u1');
      await expectLater(sut.expire('t1'), isFull);
      expect(sut.active.value, isNull);
    });

    test('never lets someone in for a moment who still has to enter their PIN', () async {
      final sut = AccountStore(MemoryStore());
      await sut.signIn(newAccount(), address: _home);
      await sut.update(sut.active.value!, (account) => account.copyWith(pin: () => '1234'));
      final seen = <String?>[];
      sut.active.listen((account) => seen.add(account?.token));

      await sut.signIn(newAccount(token: 't2'), address: _home);

      expect(seen, [null]);
    });

    test('does not bring back someone who was signed out meanwhile', () async {
      final sut = AccountStore(MemoryStore());
      await sut.signIn(newAccount(), address: _home);
      await sut.signIn(newAccount(userId: 'u2'), address: _home);
      final removed = sut.all.value.first;
      await sut.remove(removed);

      await sut.activate(removed);

      expect(sut.active.value?.userId, 'u2');
    });

    test('changes one fact without undoing a newer sign-in', () async {
      final sut = AccountStore(MemoryStore());
      await sut.signIn(newAccount(), address: _home);
      final old = sut.active.value!;
      await sut.signIn(newAccount(token: 't2'), address: _home);

      await sut.update(old, (account) => account.copyWith(userName: 'Zoe'));

      expect((sut.all.value.single.token, sut.all.value.single.userName), ('t2', 'Zoe'));
    });
  });

  group('SignIn', () {
    final server = ServerInfo(id: 's1', name: 'Home', version: '12.4.0', baseUrl: Uri.parse('http://server'));
    const session = {
      'User': {'Id': 'u1', 'Name': 'Zed'},
      'AccessToken': 't1',
    };

    (SignIn, AccountStore, FakeServer) newSut(Map<String, Object?> answers) {
      final transport = FakeServer(answers);
      final accounts = AccountStore(MemoryStore());
      return (
        SignIn(server: server, client: transport.client(token: null), accounts: accounts, wait: (_) async {}),
        accounts,
        transport,
      );
    }

    test('signs in with a password', () async {
      final (sut, accounts, transport) = newSut({'POST /Users/AuthenticateByName': session});

      await sut.withPassword(username: 'zed', password: 'pw');

      expect(accounts.active.value?.token, 't1');
      expect(transport.requests.single.body, {'Username': 'zed', 'Pw': 'pw'});
    });

    test('knows that someone is in before anybody hears of them', () async {
      final (sut, accounts, _) = newSut({'POST /Users/AuthenticateByName': session});
      final heard = <bool>[];
      accounts.active.listen((_) => heard.add(sut.isIn));

      await sut.withPassword(username: 'zed', password: 'pw');

      expect(heard, [true]);
    });

    test('takes the space of a suggested word off the name, and leaves the password as it is', () async {
      final (sut, _, transport) = newSut({'POST /Users/AuthenticateByName': session});

      await sut.withPassword(username: 'zed ', password: ' pw ');

      expect(transport.requests.single.body, {'Username': 'zed', 'Pw': ' pw '});
    });

    test('asks for a new password without that space', () async {
      final (sut, _, transport) = newSut({
        'POST /Users/ForgotPassword': {'Action': 'PinCode'},
      });

      await sut.forgotPassword('zed ');

      expect(transport.requests.single.body, {'EnteredUsername': 'zed'});
    });

    group('that was given up before the answer came', () {
      const answer = {
        'User': {'Id': 'u1', 'Name': 'Zed'},
        'AccessToken': 't2',
      };

      test('does not take over from whoever is watching now', () async {
        final held = Completer<Object?>();
        final (sut, accounts, _) = newSut({'POST /Users/AuthenticateByName': held});
        await accounts.signIn(newAccount(userId: 'u2'), address: _home);
        final result = sut.withPassword(username: 'zed', password: 'pw');

        sut.cancel();
        held.complete(answer);

        expect(await result, isNull);
        expect(sut.isIn, isFalse);
        expect(accounts.active.value?.userId, 'u2');
        expect(accounts.all.value, hasLength(1));
      });

      test('still keeps the new token of someone known, because the server ended the old one', () async {
        final held = Completer<Object?>();
        final (sut, accounts, _) = newSut({'POST /Users/AuthenticateByName': held});
        await accounts.signIn(newAccount(), address: _home);
        await accounts.signIn(newAccount(userId: 'u2'), address: _home);
        final result = sut.withPassword(username: 'zed', password: 'pw');

        sut.cancel();
        held.complete(answer);
        await result;

        expect(accounts.active.value?.userId, 'u2');
        expect(accounts.all.value.first.token, 't2');
      });

      test('goes on with the new token when it was whoever is watching', () async {
        final held = Completer<Object?>();
        final (sut, accounts, server) = newSut({'POST /Users/AuthenticateByName': held});
        await accounts.signIn(newAccount(), address: _home);
        final result = sut.withPassword(username: 'zed', password: 'pw');

        sut.cancel();
        held.complete(answer);
        await result;

        expect(accounts.active.value?.token, 't2');
        expect(server.to('/Sessions/Logout'), isEmpty);
      });

      test('ends the sign-in of someone who was never here', () async {
        final held = Completer<Object?>();
        final (sut, accounts, server) = newSut({'POST /Users/AuthenticateByName': held, 'POST /Sessions/Logout': 500});
        final result = sut.withPassword(username: 'zed', password: 'pw');

        sut.cancel();
        held.complete(answer);
        await result;
        await pumpEventQueue();

        expect(accounts.all.value, isEmpty);
        expect(server.to('/Sessions/Logout').single.headers['Authorization'], contains('t2'));
      });
    });

    test('keeps nobody signed in after a wrong password', () async {
      final (sut, accounts, _) = newSut({'POST /Users/AuthenticateByName': 401});

      await expectLater(sut.withPassword(username: 'zed', password: 'x'), throwsA(isA<RequestRejected>()));
      expect(accounts.all.value, isEmpty);
    });

    test('waits for Quick Connect approval through a dropped connection', () async {
      final (sut, accounts, _) = newSut({
        'POST /QuickConnect/Initiate': {'Code': '123456', 'Secret': 'x'},
        'GET /QuickConnect/Connect': const Sequence([
          {'Authenticated': false},
          ServerUnreachable(''),
          {'Authenticated': true},
        ]),
        'POST /Users/AuthenticateWithQuickConnect': session,
      });
      final codes = <String>[];

      await sut.quickConnect(onCode: codes.add).run();

      expect(codes, ['123456']);
      expect(accounts.active.value?.userId, 'u1');
    });

    test('shows a new code when one expires', () async {
      final (sut, _, _) = newSut({
        'POST /QuickConnect/Initiate': const Sequence([
          {'Code': '111111', 'Secret': 'a'},
          {'Code': '222222', 'Secret': 'b'},
        ]),
        'GET /QuickConnect/Connect': const Sequence([
          404,
          {'Authenticated': true},
        ]),
        'POST /Users/AuthenticateWithQuickConnect': session,
      });
      final codes = <String>[];

      await sut.quickConnect(onCode: codes.add).run();

      expect(codes, ['111111', '222222']);
    });

    test('does not sign in when cancelled at the last moment', () async {
      late final void Function() cancel;
      final (sut, accounts, _) = newSut({
        'POST /QuickConnect/Initiate': {'Code': '123456', 'Secret': 'x'},
        'GET /QuickConnect/Connect': {'Authenticated': true},
        'POST /Users/AuthenticateWithQuickConnect': () {
          cancel();
          return session;
        },
      });
      cancel = sut.cancel;

      expect(await sut.quickConnect(onCode: (_) {}).run(), isNull);
      expect(accounts.active.value, isNull);
    });

    test('does not sign in after being cancelled', () async {
      final (sut, accounts, transport) = newSut({
        'POST /QuickConnect/Initiate': {'Code': '123456', 'Secret': 'x'},
        'GET /QuickConnect/Connect': {'Authenticated': true},
      });

      expect(await sut.quickConnect(onCode: (_) => sut.cancel()).run(), isNull);
      expect(accounts.active.value, isNull);
      expect(transport.to('/Users/AuthenticateWithQuickConnect'), isEmpty);
    });

    test('tells what whoever runs the server has to say', () async {
      final (sut, _, _) = newSut({
        'GET /Branding/Configuration': {'LoginDisclaimer': '**Welcome** to [us](https://example.com)'},
      });

      expect(await sut.getMessage(), 'Welcome to us');
    });

    group('with a PIN instead of a forgotten password', () {
      test('sends it the way the server compares it', () async {
        final (sut, _, transport) = newSut({
          'POST /Users/ForgotPassword/Pin': {'Success': true},
        });

        expect(await sut.redeemPin('d1-85 01-72'), 'D1850172');
        expect(transport.requests.single.body, {'Pin': 'D1850172'});
      });

      test('says when it is not the right one', () async {
        final (sut, _, _) = newSut({'POST /Users/ForgotPassword/Pin': 404});

        expect(await sut.redeemPin('AA'), isNull);
      });

      test('does not take trouble on the server for a wrong PIN', () async {
        final (sut, _, _) = newSut({'POST /Users/ForgotPassword/Pin': 500});

        await expectLater(sut.redeemPin('AA'), throwsA(isA<RequestRejected>()));
      });
    });
  });
}

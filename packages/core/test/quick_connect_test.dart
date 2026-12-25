import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'quick_connect_server.dart';

final _home = Uri.parse('http://server');

class _Context {
  _Context({
    int places = 3,
    Map<String, Object?> answers = const {},
    Map<int, void Function(_Context ctx)> atPause = const {},
  }) {
    server = FakeServer({...door.answers, 'POST /Sessions/Logout': 204, ...answers});
    signIn = SignIn(
      server: ServerInfo(id: 's1', name: 'Home', version: '12.4.0', baseUrl: _home),
      client: server.client(token: null),
      accounts: accounts,
      wait: (duration) async {
        pauses.add(duration);
        atPause[pauses.length]?.call(this);
      },
    );
    sut = signIn.quickConnect(places: places, onLate: late.add);
  }

  final door = QuickConnectServer();
  final accounts = AccountStore(MemoryStore());
  final pauses = <Duration>[];
  final late = <Account>[];
  late final FakeServer server;
  late final SignIn signIn;
  late final QuickConnect sut;

  /// Lets [person] in with the number at [index], as another device does.
  void approve(String person, int index) => door.approve(sut.codes.value[index], person: person, by: person);

  List<String> get here => [for (final account in accounts.all.value) account.userId];
}

void main() {
  test('lets in whoever types the number, and nobody has to wait after that', () async {
    final ctx = _Context(places: 6, atPause: {2: (ctx) => ctx.approve('amy', 0)});

    final account = await ctx.sut.run();

    expect(account?.userId, 'amy');
    expect(ctx.accounts.active.value?.token, 'new token of amy');
    expect(ctx.pauses.take(3), [quickConnectPollInterval, quickConnectPollInterval, lateGuestInterval]);
  });

  test('has the number to type before the others are there', () async {
    final held = Completer<Object?>();
    final ctx = _Context(
      places: 2,
      answers: {
        'POST /QuickConnect/Initiate': Sequence([
          {'Code': '111111', 'Secret': 'a'},
          held,
        ]),
      },
      atPause: {1: (ctx) => ctx.signIn.cancel()},
    );
    final heard = <String?>[];
    ctx.sut.code.listen(heard.add);

    final result = ctx.sut.run();
    await pumpEventQueue();
    expect(heard, ['111111']);
    expect(ctx.sut.codes.value, isEmpty);

    held.complete({'Code': '222222', 'Secret': 'b'});
    await result;
    expect(ctx.sut.codes.value, ['111111', '222222']);
  });

  test('has one place for each number that the server gives', () async {
    final ctx = _Context(places: 6, atPause: {1: (ctx) => ctx.signIn.cancel()});
    ctx.door.left = 4;

    await ctx.sut.run();

    expect(ctx.sut.codes.value, hasLength(4));
    expect(ctx.sut.codes.value.first, ctx.sut.code.value);
  });

  test('asks about no more than two numbers while nobody comes', () async {
    final ctx = _Context(places: 6, atPause: {3: (ctx) => ctx.signIn.cancel()});

    await ctx.sut.run();

    expect(ctx.server.to('/QuickConnect/Connect'), hasLength(lessThanOrEqualTo(6)));
    expect(ctx.server.to('/QuickConnect/Connect').map((request) => request.uri.query).toSet(), hasLength(2));
  });

  test('lets in several at once, and the one with the first number watches', () async {
    final ctx = _Context(
      atPause: {
        1: (ctx) => ctx
          ..approve('ben', 1)
          ..approve('cat', 2)
          ..approve('amy', 0),
      },
    );
    final shown = <List<String>>[];
    ctx.sut.arrived.listen((people) => shown.add([for (final account in people) account.userName]));

    final account = await ctx.sut.run();

    expect(account?.userId, 'amy');
    expect(ctx.accounts.active.value?.userId, 'amy');
    expect(ctx.here, ['amy', 'ben', 'cat']);
    expect([for (final account in ctx.accounts.all.value) account.token], everyElement(startsWith('new token of ')));
    expect(shown.last, ['Amy', 'Ben', 'Cat']);
    expect(ctx.pauses, [quickConnectPollInterval, welcomeDelay], reason: 'every number is used');
  });

  test('misses nobody who came while it was looking', () async {
    late final _Context ctx;
    ctx = _Context(
      atPause: {1: (ctx) => ctx.approve('amy', 0)},
      answers: {
        'POST /Users/AuthenticateWithQuickConnect': (ApiRequest request) {
          if (!ctx.door.approved.containsValue('ben')) {
            ctx.approve('ben', 1);
          }
          return (ctx.door.answers['POST /Users/AuthenticateWithQuickConnect']! as Object Function(ApiRequest))(
            request,
          );
        },
      },
    );

    await ctx.sut.run();

    expect(ctx.here, ['amy', 'ben']);
  });

  test('goes on without the first one when nobody else comes any more', () async {
    final ctx = _Context(atPause: {2: (ctx) => ctx.approve('ben', 1)});

    final account = await ctx.sut.run();

    expect(account?.userId, 'ben');
    expect(ctx.pauses.where((pause) => pause == quickConnectPollInterval), hasLength(2 + 3));
  });

  test('goes on at once when somebody wants it to', () async {
    final ctx = _Context(atPause: {1: (ctx) => ctx.approve('ben', 1), 2: (ctx) => ctx.sut.goOn()});

    expect((await ctx.sut.run())?.userId, 'ben');
    expect(ctx.pauses.take(3), [quickConnectPollInterval, quickConnectPollInterval, lateGuestInterval]);
  });

  test('begins with new numbers when the first one has expired', () async {
    final ctx = _Context(atPause: {1: (ctx) => ctx.door.forgetCodes(), 2: (ctx) => ctx.approve('amy', 0)});
    final shown = <String?>[];
    ctx.sut.code.listen(shown.add);

    await ctx.sut.run();

    expect(shown, hasLength(2));
    expect(ctx.accounts.active.value?.userId, 'amy');
  });

  test('keeps those who are in when the others can no longer come', () async {
    final ctx = _Context(atPause: {1: (ctx) => ctx.approve('ben', 1), 2: (ctx) => ctx.door.forgetCodes()});

    expect((await ctx.sut.run())?.userId, 'ben');
  });

  test('keeps those who are in when the server fails', () async {
    final ctx = _Context(
      atPause: {1: (ctx) => ctx.approve('ben', 1), 2: (ctx) => ctx.server.answers['GET /QuickConnect/Connect'] = 500},
    );

    expect((await ctx.sut.run())?.userId, 'ben');
  });

  test('says so when the server fails before anybody is in', () async {
    final ctx = _Context(atPause: {1: (ctx) => ctx.server.answers['GET /QuickConnect/Connect'] = 500});

    await expectLater(ctx.sut.run(), throwsA(isA<RequestRejected>()));
  });

  test('goes on through a dropped connection', () async {
    final ctx = _Context(
      atPause: {
        1: (ctx) => ctx.server.answers['GET /QuickConnect/Connect'] = const ServerUnreachable(''),
        2: (ctx) {
          ctx.server.answers.addAll(ctx.door.answers);
          ctx.approve('amy', 0);
        },
      },
    );

    expect((await ctx.sut.run())?.userId, 'amy');
  });

  test('adds those whom a second phone lets in when the first one is done', () async {
    final ctx = _Context(atPause: {1: (ctx) => ctx.approve('amy', 0), 3: (ctx) => ctx.approve('ben', 1)});

    await ctx.sut.run();
    // As the page does that has nothing more to show.
    ctx.signIn.cancel();
    await pumpEventQueue();

    expect(ctx.here, ['amy', 'ben']);
    expect(ctx.accounts.active.value?.userId, 'amy');
    expect(ctx.late.single.userName, 'Ben');
  });

  test('adds them for as long as the server keeps the numbers and lets that phone use them', () async {
    final ctx = _Context(atPause: {1: (ctx) => ctx.approve('amy', 0), 100: (ctx) => ctx.approve('ben', 1)});

    await ctx.sut.run();
    await pumpEventQueue(times: 2000);

    expect(ctx.pauses.take(100).skip(1), everyElement(lateGuestInterval));
    expect(ctx.late.single.userName, 'Ben');
  });

  test('looks for them no longer than that', () async {
    final ctx = _Context(atPause: {1: (ctx) => ctx.approve('amy', 0)});

    await ctx.sut.run();
    await pumpEventQueue(times: 2000);

    expect(ctx.pauses.where((pause) => pause == lateGuestInterval), hasLength(120));
  });

  for (final (index, person) in ['amy', 'ben'].indexed) {
    test('leaves the PIN that number $index had here, because an administrator can have let them in', () async {
      final ctx = _Context(
        atPause: {
          1: (ctx) => ctx
            ..approve('ben', 1)
            ..approve('amy', 0),
        },
      );
      final known = Account(serverId: 's1', serverName: 'Home', userId: person, userName: person, token: 'old');
      await ctx.accounts.signIn(known, address: _home);
      await ctx.accounts.update(known, (known) => known.copyWith(pin: () => '1234'));

      await ctx.sut.run();

      final now = ctx.accounts.find(known.id)!;
      expect((now.pin, now.token), ('1234', 'new token of $person'));
      expect(ctx.accounts.active.value?.userId, 'amy', reason: 'they are in this once');
    });
  }

  group('somebody whom two phones let in', () {
    test('is there once, with the sign-in that the server has kept', () async {
      final ctx = _Context(
        atPause: {
          1: (ctx) => ctx
            ..approve('amy', 0)
            ..approve('amy', 1)
            ..approve('ben', 2),
        },
      );
      final shown = <List<String>>[];
      ctx.sut.arrived.listen((people) => shown.add([for (final account in people) account.userName]));

      await ctx.sut.run();

      expect(ctx.here, ['amy', 'ben']);
      expect(ctx.accounts.active.value?.token, 'newer token of amy');
      expect(shown.last, ['Amy', 'Ben']);
    });

    test('has the later sign-in also when the server takes long for the earlier one', () async {
      Map<String, Object?> amy(String token) => {
        'User': {'Id': 'amy', 'Name': 'Amy'},
        'AccessToken': token,
      };
      final held = Completer<Object?>();
      final ctx = _Context(
        places: 2,
        answers: {
          'POST /Users/AuthenticateWithQuickConnect': Sequence([held, amy('second')]),
        },
        atPause: {
          1: (ctx) => ctx
            ..approve('amy', 0)
            ..approve('amy', 1),
        },
      );

      final result = ctx.sut.run();
      await pumpEventQueue();
      held.complete(amy('first'));

      expect((await result)?.token, 'second');
      expect(ctx.accounts.all.value, hasLength(1));
    });

    test('goes on with the newer sign-in when the second phone comes later, without a word', () async {
      final ctx = _Context(atPause: {1: (ctx) => ctx.approve('amy', 0), 3: (ctx) => ctx.approve('amy', 1)});

      await ctx.sut.run();
      await pumpEventQueue();

      expect(ctx.here, ['amy']);
      expect(ctx.accounts.active.value?.token, 'newer token of amy');
      expect(ctx.late, isEmpty);
    });
  });

  group('that is given up', () {
    test('lets nobody in', () async {
      final ctx = _Context(
        atPause: {
          1: (ctx) => ctx
            ..approve('amy', 0)
            ..signIn.cancel(),
        },
      );

      expect(await ctx.sut.run(), isNull);
      expect(ctx.accounts.active.value, isNull);
      expect(ctx.server.to('/Users/AuthenticateWithQuickConnect'), isEmpty);
    });

    test('ends the sign-ins of those who were in already', () async {
      final ctx = _Context(atPause: {1: (ctx) => ctx.approve('ben', 1), 2: (ctx) => ctx.signIn.cancel()});

      expect(await ctx.sut.run(), isNull);
      expect(ctx.here, isEmpty);
      expect(ctx.server.to('/Sessions/Logout').single.headers['Authorization'], contains('ben'));
    });
  });
}

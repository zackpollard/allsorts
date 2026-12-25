import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'quick_connect_server.dart';

/// A phone with the [here], of whom the first is watching. Everybody's token is their ID.
class _Context {
  _Context(this.here, {int numbers = 3, Map<String, Object?> answers = const {}}) {
    server = FakeServer({...door.answers, ...answers});
    codes = [for (var i = 0; i < numbers; i++) door.giveCode()];
  }

  final List<String> here;
  final door = QuickConnectServer();
  final accounts = AccountStore(MemoryStore());
  late final FakeServer server;
  late final List<String> codes;
  late final LettingIn sut;

  Account _newAccount(String id, {String serverId = 's1', String? token}) =>
      Account(serverId: serverId, serverName: 'Home', userId: id, userName: door.people[id]!, token: token ?? id);

  Future<void> start({
    Set<String> withPin = const {},
    Set<String> signedOut = const {},
    bool isElsewhere = false,
    String? wantedId,
  }) async {
    for (final id in here.reversed) {
      await accounts.signIn(_newAccount(id), address: Uri.parse('http://server'));
    }
    if (isElsewhere) {
      await accounts.signIn(_newAccount('amy', serverId: 's2'), address: Uri.parse('http://other'));
    }
    for (final id in withPin) {
      await accounts.update(_newAccount(id), (known) => known.copyWith(pin: () => '1234'));
    }
    for (final id in signedOut) {
      await accounts.expire(id);
    }
    sut = LettingIn(
      request: DeviceRequest(server: Uri.parse('http://elsewhere'), codes: codes, device: 'TV'),
      serverId: 's1',
      accounts: accounts,
      clientOf: (account) => server.client(token: account.token),
      logger: MemoryLogger(),
      wantedId: wantedId,
    );
  }

  Account person(String id) => [...sut.here, ...sut.others.value].firstWhere((account) => account.userId == id);

  List<String> get others => [for (final account in sut.others.value) account.userName];
}

void main() {
  group('here', () {
    test('has whoever is watching first, and nobody of another server or without a sign-in', () async {
      final ctx = _Context(['ben', 'amy', 'cat']);
      await ctx.start(signedOut: {'cat'});

      expect([for (final account in ctx.sut.here) account.userId], ['ben', 'amy']);
    });

    test('is there as well when somebody on another server is watching', () async {
      final ctx = _Context(['ben', 'amy']);
      await ctx.start(isElsewhere: true);

      expect([for (final account in ctx.sut.here) account.userId], ['amy', 'ben']);
    });
  });

  group('likely', () {
    test('is whoever is watching, whatever PIN they have', () async {
      final ctx = _Context(['amy', 'ben']);
      await ctx.start(withPin: {'amy'});

      expect(ctx.sut.likely?.userId, 'amy');
    });

    test('is nobody among several while somebody of another server is watching', () async {
      final ctx = _Context(['amy', 'ben']);
      await ctx.start(isElsewhere: true);

      expect(ctx.sut.likely, isNull);
    });

    for (final (withPin, who) in [
      (<String>{}, 'amy'),
      ({'amy'}, null),
    ]) {
      test('is ${who ?? 'nobody'} when there is only one, with a PIN for $withPin', () async {
        final ctx = _Context(['amy']);
        await ctx.start(withPin: withPin, isElsewhere: true);

        expect(ctx.sut.likely?.userId, who);
      });
    }
  });

  group('likely, once somebody was chosen for the device', () {
    test('is them, and not whoever is watching', () async {
      final ctx = _Context(['dan', 'ben']);
      await ctx.start(wantedId: 'ben');

      expect(ctx.sut.likely?.userId, 'ben');
    });

    test('is nobody until it is known that they are on the server', () async {
      final ctx = _Context(['dan']);
      await ctx.start(wantedId: 'ben');
      expect(ctx.sut.likely, isNull);

      await ctx.sut.look();

      expect(ctx.sut.likely?.userId, 'ben');
    });

    test('is nobody while they have a PIN to enter here', () async {
      final ctx = _Context(['dan', 'ben']);
      await ctx.start(wantedId: 'ben', withPin: {'ben'});
      await ctx.sut.look();

      expect(ctx.sut.likely, isNull);
    });
  });

  group('others', () {
    test('are everybody else on the server, when an administrator is here', () async {
      final ctx = _Context(['amy', 'dan']);
      await ctx.start();

      await ctx.sut.look();

      expect(ctx.others, ['Ben', 'Cat']);
      expect(ctx.person('ben').isSignedOut, isTrue);
    });

    test('are nobody when none is', () async {
      final ctx = _Context(['amy', 'ben']);
      await ctx.start();

      await ctx.sut.look();

      expect(ctx.others, isEmpty);
      expect(ctx.server.to('/Users'), isEmpty);
    });

    test('are there only once an administrator with a PIN has entered it', () async {
      final ctx = _Context(['amy', 'dan']);
      await ctx.start(withPin: {'dan'});

      await ctx.sut.look();
      expect(ctx.others, isEmpty);

      await ctx.sut.lookFor(ctx.person('dan'));
      expect(ctx.others, ['Ben', 'Cat']);
    });

    test('are there for an administrator with a PIN who is watching', () async {
      final ctx = _Context(['dan', 'amy']);
      await ctx.start(withPin: {'dan', 'amy'});

      await ctx.sut.look();

      expect(ctx.others, ['Ben', 'Cat']);
      expect(ctx.sut.isLocked(ctx.person('dan')), isFalse);
      expect(ctx.sut.isLocked(ctx.person('amy')), isTrue);
    });

    test('has whoever is here without a sign-in', () async {
      final ctx = _Context(['dan', 'amy']);
      await ctx.start(signedOut: {'amy'});

      await ctx.sut.look();

      expect(ctx.others, ['Amy', 'Ben', 'Cat']);
    });

    for (final (what, answer) in [('fails', 500), ('is away', const ServerUnreachable(''))]) {
      test('are nobody when the server $what', () async {
        final ctx = _Context(['dan'], answers: {'GET /Users': answer});
        await ctx.start();

        await ctx.sut.look();

        expect(ctx.others, isEmpty);
      });
    }
  });

  group('letIn', () {
    test('gives everybody a number of their own, and the first one last, because the device goes by that', () async {
      final ctx = _Context(['amy', 'ben', 'cat']);
      await ctx.start();

      final failures = await ctx.sut.letIn([ctx.person('amy'), ctx.person('ben'), ctx.person('cat')]);

      expect(failures, isEmpty);
      expect(ctx.door.tried, [('ben', ctx.codes[1]), ('cat', ctx.codes[2]), ('amy', ctx.codes[0])]);
      expect(ctx.sut.places, 3);
    });

    test('has everybody do it for themselves, and an administrator for the others', () async {
      final ctx = _Context(['amy', 'dan']);
      await ctx.start();
      await ctx.sut.look();

      final failures = await ctx.sut.letIn([ctx.person('amy'), ctx.person('ben'), ctx.person('dan')]);

      expect(failures, isEmpty);
      final tokens = [
        for (final request in ctx.server.to('/QuickConnect/Authorize'))
          RegExp('Token="([^"]+)"').firstMatch(request.headers['Authorization']!)![1],
      ];
      expect(tokens, ['dan', 'dan', 'amy']);
    });

    test('takes a number that is left when another phone has used one', () async {
      final ctx = _Context(['amy', 'ben'], numbers: 4);
      await ctx.start();
      ctx.door.approve(ctx.codes[0], person: 'cat', by: 'cat');

      expect(await ctx.sut.letIn([ctx.person('amy'), ctx.person('ben')]), isEmpty);
      expect(ctx.door.approved, {ctx.codes[0]: 'cat', ctx.codes[1]: 'ben', ctx.codes[2]: 'amy'});
    });

    test('never gives two people the same number', () async {
      final ctx = _Context(['amy', 'ben', 'cat'], numbers: 5);
      await ctx.start();
      for (final code in ctx.codes.take(2)) {
        ctx.door.approve(code, person: 'dan', by: 'dan');
      }

      expect(await ctx.sut.letIn([ctx.person('amy'), ctx.person('ben'), ctx.person('cat')]), isEmpty);
      expect(ctx.door.approved.values.toSet(), {'dan', 'amy', 'ben', 'cat'});
    });

    test('says of everybody that the device no longer waits', () async {
      final ctx = _Context(['amy', 'ben']);
      await ctx.start();
      ctx.door.forgetCodes();

      final failures = await ctx.sut.letIn([ctx.person('amy'), ctx.person('ben')]);

      expect(failures.keys.map((account) => account.userId), unorderedEquals(['amy', 'ben']));
      expect(failures.values, everyElement(isA<CodeGone>()));
    });

    test('says who is not in, and lets in the others', () async {
      final ctx = _Context(['amy', 'ben', 'cat']);
      await ctx.start();
      final answer = ctx.door.answers['POST /QuickConnect/Authorize']! as Object Function(ApiRequest);
      ctx.server.answers['POST /QuickConnect/Authorize'] = (ApiRequest request) =>
          request.uri.queryParameters['userId'] == 'ben' ? const ApiResponse(401) : answer(request);

      final failures = await ctx.sut.letIn([ctx.person('amy'), ctx.person('ben'), ctx.person('cat')]);

      expect(failures.keys.single.userId, 'ben');
      expect(failures.values.single, isA<RequestRejected>());
      expect(ctx.door.approved.values, ['cat', 'amy']);
      expect(ctx.sut.arrived.map((account) => account.userId), ['cat', 'amy']);
    });

    test('gives the next one the number of somebody who is not in, because the device asks about two', () async {
      final ctx = _Context(['amy', 'ben', 'cat']);
      await ctx.start();
      final answer = ctx.door.answers['POST /QuickConnect/Authorize']! as Object Function(ApiRequest);
      ctx.server.answers['POST /QuickConnect/Authorize'] = (ApiRequest request) =>
          request.uri.queryParameters['userId'] == 'cat' ? answer(request) : const ApiResponse(403);

      final failures = await ctx.sut.letIn([ctx.person('amy'), ctx.person('ben'), ctx.person('cat')]);

      expect(failures.keys.map((account) => account.userId), ['ben', 'amy']);
      expect(ctx.door.approved, {ctx.codes[1]: 'cat'});
    });

    test('says so when the server is gone in the middle', () async {
      final ctx = _Context(['amy', 'ben']);
      await ctx.start();
      ctx.server.answers['POST /QuickConnect/Authorize'] = const Sequence([true, ServerUnreachable('')]);

      final failures = await ctx.sut.letIn([ctx.person('amy'), ctx.person('ben')]);

      expect(failures.keys.single.userId, 'amy');
    });
  });
}

@Tags(['live'])
library;

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'live.dart';

/// Loses the answers to one path, which the server has heard all the same.
class _Holes implements ApiTransport {
  _Holes(this._inner);

  final ApiTransport _inner;
  String? lost;

  @override
  Future<ApiResponse> send(ApiRequest request) async {
    final response = await _inner.send(request);
    if (lost case final path? when request.uri.path.endsWith(path)) {
      throw const ServerUnreachable('lost');
    }

    return response;
  }
}

/// Has a real server let a pretended Chromecast in. What is changed there for it is put back.
void main() => withServer('cast', (find) {
  late JellyfinClient person;
  late Account account;
  late CastSignIn sut;
  late _Holes transport;

  /// Somebody signed in on the phone called [phone], and what a Chromecast gets from there.
  Future<(JellyfinClient, Account)> signIn(String phone, {String? name}) async {
    final LiveContext(:client, :user) = find();
    final ClientIdentity(client: app, :version) = client.identity;
    final anonymous = JellyfinClient(
      route: client.route,
      identity: ClientIdentity(client: app, version: version, device: phone, deviceId: 'cast-test-$phone'),
      transport: transport,
    );
    // Lets the phone in the same way, because only the server's owner is known by a password here.
    final pending = await anonymous.authentication.initiateQuickConnect();
    final others = await client.user.getUsers();
    final userId = name == null ? user.id! : others.firstWhere((other) => other.name == name).id!;
    await client.authentication.authorizeQuickConnect(code: pending.code, userId: userId);
    final result = await anonymous.authentication.authenticateWithQuickConnect(
      body: QuickConnectDto.of(secret: pending.secret),
    );
    final token = result.accessToken!;
    return (
      anonymous.withToken(token),
      Account(serverId: 's', serverName: 's', userId: userId, userName: result.user!.name!, token: token),
    );
  }

  CastSignIn newSignIn(JellyfinClient client, Account account) =>
      CastSignIn(client: client, account: account, store: MemoryStore(), logger: find().logger);

  /// What the server calls whoever comes with [token], as a page on a TV would. Null when it does not let them in.
  Future<String?> greet(String token) async {
    final LiveContext(:client) = find();
    final page = JellyfinClient(
      route: client.route,
      identity: const ClientIdentity(client: 'page', version: '1', device: 'Den', deviceId: 'cast-test-page'),
      transport: client.transport,
      token: token,
    );
    try {
      return (await page.user.getCurrentUser()).name;
    } on RequestRejected catch (error) {
      expect(error.statusCode, 401);
      return null;
    }
  }

  /// Has the server owner's [change] hold while [body] runs.
  Future<void> withPolicy(UserPolicy Function(Map<String, Object?> policy) change, Future<void> Function() body) async {
    final users = find().client.user;
    final policy = (await users.getUserById(userId: account.userId)).policy!;
    await users.updateUserPolicy(userId: account.userId, body: change({...policy.json}));
    try {
      await body();
    } finally {
      await users.updateUserPolicy(userId: account.userId, body: policy);
    }
  }

  setUp(() async {
    transport = _Holes(find().client.transport);
    (person, account) = await signIn('phone', name: 'junior');
    sut = newSignIn(person, account);
  });

  tearDown(() async {
    await sut.end();
    if (await greet(person.token!) != null) {
      await person.session.reportSessionEnded();
    }
  });

  test('a device plays for the person under a token of its own, and only with the last one', () async {
    final first = await sut.renew(name: 'Den');
    final devices = await find().client.device.getDevices();
    final [device] = [...devices.items.where((device) => device.id!.startsWith('cast-test-phone-cast'))];
    expect((device.name, device.lastUserName), ('Den', account.userName));
    expect((first != person.token, await greet(first)), (true, account.userName));

    final second = await sut.renew(name: 'Kitchen');
    expect((await greet(first), await greet(second), sut.token), (null, account.userName, second));
    expect(await greet(person.token!), account.userName);
  });

  test('two people on one phone do not end what the other one plays', () async {
    final (guest, other) = await signIn('phone', name: 'guest');
    final theirs = newSignIn(guest, other);
    final mine = await sut.renew(name: 'Den');
    final token = await theirs.renew(name: 'Den');
    expect((await greet(mine), await greet(token)), (account.userName, 'guest'));

    await theirs.end();
    expect((await greet(mine), await greet(token), await greet(guest.token!)), (account.userName, null, 'guest'));
    await guest.session.reportSessionEnded();
  });

  test('two phones of one person do not end what the other one plays', () async {
    final (tablet, same) = await signIn('tablet', name: 'junior');
    final other = newSignIn(tablet, same);
    final mine = await sut.renew(name: 'Den');
    final theirs = await other.renew(name: 'Den');
    expect((await greet(mine), await greet(theirs)), (account.userName, account.userName));

    await other.end();
    expect(await greet(mine), account.userName);
    await tablet.session.reportSessionEnded();
  });

  test('ending it leaves the person signed in, and them signing out leaves it to be ended', () async {
    final first = await sut.renew(name: 'Den');
    await sut.end();
    expect((await greet(first), await greet(person.token!), sut.token), (null, account.userName, person.token));

    final second = await sut.renew(name: 'Den');
    await person.session.reportSessionEnded();
    expect(await greet(second), account.userName);

    await sut.end();
    expect(await greet(second), isNull);
  });

  for (final (what, path) in [
    ('letting it in', '/QuickConnect/Authorize'),
    ('its token', '/Users/AuthenticateWithQuickConnect'),
  ]) {
    test('one that the server made without us hearing of $what is ended too', () async {
      Future<int> count() async => (await find().client.device.getDevices()).items
          .where((device) => device.id!.startsWith('cast-test-phone-cast'))
          .length;
      final first = await sut.renew(name: 'Den');
      final before = await count();

      transport.lost = path;
      await expectLater(sut.renew(name: 'Den'), throwsA(isA<ServerUnreachable>()));
      transport.lost = null;
      expect((await greet(first), await count()), (null, before));

      await sut.end();
      expect((await count(), sut.token), (before - 1, person.token));
    });
  }

  test('a sign-in that the server has ended lets nobody in', () async {
    await person.session.reportSessionEnded();

    await expectLater(
      sut.renew(name: 'Den'),
      throwsA(isA<RequestRejected>().having((error) => error.isUnauthorized, 'isUnauthorized', isTrue)),
    );
  });

  test('without Quick Connect it is that of the person', () async {
    final own = await sut.renew(name: 'Den');
    final settings = find().client.system;
    final before = await settings.getConfiguration();
    await settings.updateConfiguration(body: ServerConfiguration({...before.json, 'QuickConnectAvailable': false}));
    try {
      expect(await sut.renew(name: 'Den'), person.token);
      expect((await greet(own), await greet(person.token!)), (null, account.userName));
    } finally {
      await settings.updateConfiguration(body: before);
    }
  });

  for (final (what, change) in <(String, Map<String, Object?>)>[
    ('one session at a time', {'MaxActiveSessions': 1}),
    (
      'no device but the phone',
      {
        'EnableAllDevices': false,
        'EnabledDevices': ['cast-test-phone'],
      },
    ),
  ]) {
    test('for someone who may have $what it is their own', () async {
      expect(await greet(person.token!), account.userName);
      await withPolicy((policy) => UserPolicy({...policy, ...change}), () async {
        expect(await sut.renew(name: 'Den'), person.token);
      });
    });
  }

  test('nothing of it is in what the app notes', () {
    expect(find().logger.notes, isNotEmpty);
    expect(find().logger.notes, everyElement(isNot(matches('[0-9a-f]{16}'))));
  });
});

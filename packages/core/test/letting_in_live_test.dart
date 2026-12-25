@Tags(['live'])
library;

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'live.dart';

/// A pretended phone lets people of a real server in on a pretended TV. They are made for that, and gone afterwards.
void main() => withServer('guests', (find) {
  final people = <String, UserDto>{};
  final accounts = <String, AccountStore>{};

  JellyfinClient newClient(String device, {String? token}) {
    final LiveContext(:client) = find();
    return JellyfinClient(
      route: client.route,
      identity: ClientIdentity(client: 'core-test', version: '1', device: device, deviceId: 'guests-test-$device'),
      transport: client.transport,
      token: token,
    );
  }

  Future<ServerInfo> findServer() async {
    final LiveContext(:client) = find();
    final info = await client.system.getPublicSystemInfo();
    return ServerInfo(id: info.id!, name: info.serverName!, version: info.version!, baseUrl: client.route.address);
  }

  AccountStore accountsOn(String device) => accounts[device] ??= AccountStore(MemoryStore());

  Future<SignIn> newSignIn(String device) async =>
      SignIn(server: await findServer(), client: newClient(device), accounts: accountsOn(device));

  Future<LettingIn> newLettingIn(QuickConnect tv, {String phone = 'phone'}) async {
    final shown = DeviceRequest.of(await findServer(), codes: tv.codes.value, device: 'TV');
    final request = DeviceRequest.tryParse('${shown.getAddress(overDoorstep: false)}')!;
    return LettingIn(
      request: request,
      serverId: request.findServer(accountsOn(phone))!,
      accounts: accountsOn(phone),
      clientOf: (account) => newClient(phone, token: account.token),
      logger: find().logger,
    );
  }

  Future<void> untilThere(QuickConnect tv) async {
    while (tv.codes.value.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  List<String> namesOn(String device) => [for (final account in accountsOn(device).all.value) account.userName];

  setUp(() async {
    accounts.clear();
    final LiveContext(:client) = find();
    for (final name in ['guests-amy', 'guests-ben', 'guests-cat']) {
      people[name] = await client.user.createUserByName(
        body: CreateUserByName.of(name: name, password: 'x'),
      );
    }
    for (final name in ['guests-ben', 'guests-amy']) {
      await (await newSignIn('phone')).withPassword(username: name, password: 'x');
    }
  });

  tearDown(() async {
    for (final person in people.values) {
      await find().client.user.deleteUser(userId: person.id!);
    }
  });

  test('lets in everybody on the phone, each with their own sign-in', () async {
    final tv = (await newSignIn('tv')).quickConnect(places: placesInCode);
    final result = tv.run();
    await untilThere(tv);
    final sut = await newLettingIn(tv);
    await sut.look();

    expect(await sut.letIn(sut.here), isEmpty);

    expect(sut.others.value, isEmpty);
    expect(sut.places, placesInCode);
    expect((await result)?.userName, 'guests-amy');
    expect(namesOn('tv'), ['guests-amy', 'guests-ben']);
    for (final account in accountsOn('tv').all.value) {
      expect((await newClient('tv', token: account.token).user.getCurrentUser()).name, account.userName);
    }
  });

  test('lets nobody do so for somebody else', () async {
    final tv = (await newSignIn('tv')).quickConnect(places: 2);
    tv.run().ignore();
    await untilThere(tv);
    final amy = accountsOn('phone').active.value!;
    final own = OwnAccount(
      client: newClient('phone', token: amy.token),
      userId: amy.userId,
    );

    final attempt = own.approveDevice(tv.codes.value[1], userId: people['guests-cat']!.id);

    await expectLater(attempt, throwsA(isA<RequestRejected>().having((error) => error.statusCode, 'status', 403)));
    await own.approveDevice(tv.code.value!);
  });

  test('has an administrator let in the others', () async {
    final LiveContext(:client, :user) = find();
    final server = await findServer();
    final keeper = Account.of(user, serverId: server.id, serverName: server.name, token: client.token);
    await accountsOn('phone').signIn(keeper, address: server.baseUrl);
    final tv = (await newSignIn('tv')).quickConnect(places: placesInCode);
    final result = tv.run();
    await untilThere(tv);
    final sut = await newLettingIn(tv);
    await sut.look();
    final cat = sut.others.value.firstWhere((account) => account.userName == 'guests-cat');

    expect(await sut.letIn([sut.here.firstWhere((account) => account.userName == 'guests-ben'), cat]), isEmpty);

    expect((await result)?.userName, 'guests-ben');
    expect(namesOn('tv'), ['guests-ben', 'guests-cat']);
  });

  test('has somebody whom two phones let in once, with the sign-in that still holds', () async {
    final tv = (await newSignIn('tv')).quickConnect(places: placesInCode);
    final result = tv.run();
    await untilThere(tv);
    final sut = await newLettingIn(tv);
    final [amy, ben] = sut.here;

    expect(await sut.letIn([ben, amy]), isEmpty);
    expect(await sut.letIn([amy, ben]), isEmpty);

    await result;
    expect(namesOn('tv'), unorderedEquals(['guests-amy', 'guests-ben']));
    for (final account in accountsOn('tv').all.value) {
      expect((await newClient('tv', token: account.token).user.getCurrentUser()).name, account.userName);
    }
  });

  test('has room for the people of two phones at the same time', () async {
    await (await newSignIn('other phone')).withPassword(username: 'guests-cat', password: 'x');
    final late = <String>[];
    final tv = (await newSignIn(
      'tv',
    )).quickConnect(places: placesInCode, onLate: (account) => late.add(account.userName));
    final result = tv.run();
    await untilThere(tv);
    final (one, other) = (await newLettingIn(tv), await newLettingIn(tv, phone: 'other phone'));

    // The server gives a number to two people when both ask for it before it has written down the first.
    final failures = await Future.wait([
      one.letIn(one.here),
      Future.delayed(const Duration(milliseconds: 300), () => other.letIn(other.here)),
    ]);

    expect(failures, everyElement(isEmpty));
    await result;
    while (namesOn('tv').length < 3) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    expect(namesOn('tv'), unorderedEquals(['guests-amy', 'guests-ben', 'guests-cat']));
  });
});

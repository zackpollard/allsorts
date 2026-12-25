import 'package:client/screens/home_shell.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../packages/core/test/quick_connect_server.dart';
import 'harness.dart';

const phoneSize = Size(390, 844);

/// A TV that has asked for so many numbers, and shows them all.
DeviceRequest newRequest(QuickConnectServer door, {int places = 1}) => DeviceRequest(
  server: Uri.parse('http://server'),
  codes: [for (var i = 0; i < places; i++) door.giveCode()],
  device: 'Bedroom TV',
);

/// A phone with people of a server that gives out numbers. Everybody's token is their ID.
class GuestContext extends TestContext {
  GuestContext(super.tester, this.door, super.answers);

  /// Those [here] are signed in, and the first of them is watching. They have the PIN 1234 where they are among
  /// [withPin]. The app was opened with the address of [linkOf], if there is one.
  static Future<GuestContext> withGuests(
    WidgetTester tester, {
    List<String> here = const ['amy'],
    Set<String> withPin = const {},
    Size phone = phoneSize,
    EdgeInsets edges = const EdgeInsets.only(top: 47, bottom: 34),
    double textScale = 1,
    bool hasCamera = true,
    bool isAskedWho = false,
    String Function(QuickConnectServer door)? linkOf,
  }) async {
    final door = QuickConnectServer();
    final ctx = GuestContext(tester, door, door.answers);
    if (hasCamera) {
      ctx.platform.codeReader = FakeCodeReader();
    }
    ctx.platform.links = FakeLinks()..first = linkOf?.call(door);
    final store = AccountStore(ctx.platform.store, use: DeviceUse.carried);
    for (final id in [...here.skip(1), here.first]) {
      final account = Account(serverId: 's1', serverName: 'Home', userId: id, userName: door.people[id]!, token: id);
      await store.signIn(account, address: Uri.parse('http://server'));
      await store.update(account, (known) => known.copyWith(pin: () => withPin.contains(id) ? '1234' : null));
    }
    DevicePreferences(ctx.platform.store, use: DeviceUse.carried).isAskingWho.value = isAskedWho;
    await ctx.begin(isSignedIn: false, phone: phone);
    setDevice(tester, edges: edges, textScale: textScale);
    await ctx.openApp();
    return ctx;
  }

  final QuickConnectServer door;

  FakeCodeReader get camera => platform.codeReader!;

  BuildContext get home => tester.element(find.byType(HomeShell));

  DeviceRequest askFor(int places) => newRequest(door, places: places);

  Future<void> show(DeviceRequest request) async {
    camera.show('${request.getAddress(overDoorstep: false)}');
    await settle();
  }

  Future<void> tap(String text) async {
    final whole = find.text(text);
    await fingers.tap(tester.getCenter((whole.evaluate().isEmpty ? find.textContaining(text) : whole).last));
    await settleMessages();
    await settle();
  }
}

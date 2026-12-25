import 'package:client/components/qr_view.dart';
import 'package:client/screens/device_request_view.dart';
import 'package:client/screens/home_shell.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../packages/core/test/quick_connect_server.dart';
import 'harness.dart';

const _info = {'Id': 's1', 'ServerName': 'Home', 'Version': '12.4.0', 'StartupWizardCompleted': true};

/// A device with nobody on it, at the page with the number.
Future<(TestContext, QuickConnectServer)> _wait(
  WidgetTester tester, {
  Size? phone,
  Size? window,
  Map<String, String>? people,
}) async {
  final door = people == null ? QuickConnectServer() : QuickConnectServer(people: people);
  final ctx = TestContext(
    tester,
    {
      ...door.answers,
      'GET /System/Info/Public': _info,
      'GET /QuickConnect/Enabled': true,
      'GET /Users/Public': <Object?>[],
    },
    nearby: [DiscoveredServer(id: 's1', name: 'Home', address: 'http://10.0.0.2:8096')],
  );
  await ctx.start(isSignedIn: false, phone: phone, window: window);
  if (phone == null) {
    await ctx.press([select]);
  } else {
    for (final name in ['Home', 'Use a device that is signed in']) {
      await ctx.fingers.tap(tester.getCenter(find.textContaining(name, findRichText: true).last));
      await ctx.settle();
    }
  }
  return (ctx, door);
}

/// Nothing waits for those who come late any more.
Future<void> _finish(TestContext ctx) async {
  await ctx.settle(lateGuestLimit);
  await ctx.finish();
}

List<String> _codesOn(WidgetTester tester) =>
    DeviceRequest.tryParse(tester.widget<QrView>(find.byType(QrView)).address)!.codes;

void main() {
  for (final (name, phone) in [('a TV', null), ('a phone', Size(390, 844))]) {
    group('$name that waits', () {
      testWidgets('shows one number, and has six in its picture for a camera', (tester) async {
        final (ctx, _) = await _wait(tester, phone: phone);
        final QrView(:address) = tester.widget(find.byType(QrView));
        final request = DeviceRequest.tryParse(address)!;

        expect(address, startsWith('http://10.0.0.2:8096/web/#/quickconnect?code=100001&'));
        expect(find.text('100 001'), findsOneWidget);
        expect(request.codes, hasLength(placesInCode));
        expect(request.device, 'Test TV');
        await ctx.shoot('waiting-${phone == null ? 'tv' : 'phone'}');
        await _finish(ctx);
      });

      testWidgets('shows who comes, and goes on by itself with the first of them', (tester) async {
        final (ctx, door) = await _wait(tester, phone: phone);
        final codes = _codesOn(tester);
        door.approve(codes[1], person: 'ben', by: 'ben');
        await ctx.settle(quickConnectPollInterval);
        expect(find.byType(Arrivals), findsOneWidget);
        expect(find.text('Ben'), findsOneWidget);
        expect(find.byType(QrView), findsNothing);

        door.approve(codes[0], person: 'amy', by: 'amy');
        await ctx.settle(quickConnectPollInterval);
        expect(find.text('Amy'), findsOneWidget);
        // A screen reader says that again whenever it changes.
        expect(
          tester.getSemantics(find.text('Signed in')),
          isSemantics(isLiveRegion: true, label: 'Signed in: Amy, Ben'),
        );
        await ctx.shoot('arrivals-${phone == null ? 'tv' : 'phone'}');
        await ctx.settle(const Duration(seconds: 3));

        expect(find.byType(HomeShell), findsOneWidget);
        expect(ctx.services.accounts.active.value?.userName, 'Amy');
        expect(ctx.services.accounts.all.value.map((account) => account.userName), ['Amy', 'Ben']);
        await _finish(ctx);
      });

      testWidgets('waits for nobody else after a press', (tester) async {
        final (ctx, door) = await _wait(tester, phone: phone);
        door.approve(_codesOn(tester)[1], person: 'ben', by: 'ben');
        await ctx.settle(quickConnectPollInterval);
        if (phone == null) {
          await ctx.press([select]);
        } else {
          await ctx.fingers.tap(tester.getCenter(find.text('Continue')));
          await ctx.settle();
        }

        expect(ctx.services.accounts.active.value?.userName, 'Ben');
        await _finish(ctx);
      });

      testWidgets('goes on at once with the only one who comes, and says who comes later', (tester) async {
        final (ctx, door) = await _wait(tester, phone: phone);
        final codes = _codesOn(tester);
        door.approve(codes[0], person: 'amy', by: 'amy');
        await ctx.settle(quickConnectPollInterval);
        await ctx.settle();
        expect(find.byType(HomeShell), findsOneWidget);

        door.approve(codes[1], person: 'cat', by: 'cat');
        await ctx.settle(lateGuestInterval);

        expect(find.text('Cat is signed in here as well'), findsOneWidget);
        expect(ctx.services.accounts.all.value.map((account) => account.userName), ['Amy', 'Cat']);
        expect(ctx.services.accounts.active.value?.userName, 'Amy');
        await _finish(ctx);
      });
    });
  }

  for (final (size, zoom) in const [(Size(1000, 600), 1.0), (Size(1280, 720), 1.25), (Size(1280, 720), 1.5)]) {
    testWidgets('five people and the button are in sight in a window of $size at $zoom', (tester) async {
      final ids = ['amy', 'ben', 'cat', 'dan', 'eve'];
      final (ctx, door) = await _wait(
        tester,
        window: size / zoom,
        people: {for (final id in ids) id: 'Bartholomew ${id.toUpperCase()}'},
      );
      final codes = _codesOn(tester);
      for (final (index, id) in ids.indexed) {
        door.approve(codes[index + 1], person: id, by: id);
      }
      await ctx.settle(quickConnectPollInterval);

      final page = Offset.zero & tester.view.physicalSize;
      for (final text in [...door.people.values, 'Continue']) {
        final place = tester.getRect(find.text(text));
        expect(page.intersect(place), place, reason: '$text is on the page');
      }
      await ctx.shoot('arrivals-window-$zoom');
      await ctx.press([select]);
      expect(find.byType(HomeShell), findsOneWidget);
      await _finish(ctx);
    });
  }
}

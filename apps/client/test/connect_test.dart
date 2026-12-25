import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

const _nobody = 'No servers found on your network';
const _home = DiscoveredServer(id: 's1', name: 'Living room', address: 'http://10.0.0.2:8096');

void main() {
  Future<TestContext> given(WidgetTester tester, {List<DiscoveredServer> nearby = const []}) async {
    final ctx = TestContext(tester, const {}, nearby: nearby);
    await ctx.start(isSignedIn: false);
    return ctx;
  }

  testWidgets('a server is found however long it took to let the app ask for one', (tester) async {
    final ctx = await given(tester);
    expect(find.text(_nobody), findsOneWidget);

    // The question of a Mac waits for its owner.
    await tester.pump(const Duration(minutes: 2));
    ctx.platform.nearby = [_home];
    await ctx.settle(const Duration(seconds: 3));

    expect(find.text('Living room'), findsOneWidget);
    expect(find.text(_nobody), findsNothing);
    await ctx.finish();
  });

  testWidgets('nothing is drawn while the search goes on', (tester) async {
    final ctx = await given(tester);
    final before = ctx.platform.searches;

    await tester.binding.delayed(const Duration(minutes: 1));

    expect(ctx.platform.searches, greaterThan(before));
    expect(tester.binding.hasScheduledFrame, isFalse);
    await ctx.finish();
  });

  testWidgets('the search ends with the first server', (tester) async {
    final ctx = await given(tester, nearby: [_home]);

    await tester.pump(const Duration(minutes: 1));

    expect(ctx.platform.searches, 1);
    await ctx.finish();
  });

  testWidgets('nobody is asked while the page is out of sight, and at once when it is back', (tester) async {
    final ctx = await given(tester);
    hideApp(tester);
    final before = ctx.platform.searches;
    await tester.pump(const Duration(minutes: 1));
    expect(ctx.platform.searches, before);

    ctx.platform.nearby = [_home];
    showApp(tester);
    await tester.pump();
    await tester.pump();

    expect(ctx.platform.searches, before + 1);
    expect(find.text('Living room'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('where the device keeps the app from the network, it says so and leads to the settings', (tester) async {
    var opened = 0;
    final ctx = TestContext(tester, const {});
    ctx.platform.refusal = SearchRefused(openSettings: () async => opened++);
    await ctx.start(isSignedIn: false);
    expect(find.text('This TV keeps Everyfin from your home network'), findsOneWidget);
    expect(find.text(_nobody), findsNothing);
    await ctx.shoot('connect_refused');

    await ctx.press([select]);
    expect(opened, 1);
    // Whoever has been to the settings comes back.
    hideApp(tester);
    ctx.platform
      ..refusal = null
      ..nearby = [_home];
    showApp(tester);
    await ctx.settle();

    expect(find.text('Living room'), findsOneWidget);
    expect(find.text('Open the settings'), findsNothing);
    await ctx.finish();
  });

  testWidgets('nothing is drawn either while the device goes on refusing', (tester) async {
    final ctx = TestContext(tester, const {});
    ctx.platform.refusal = SearchRefused(openSettings: () async {});
    await ctx.start(isSignedIn: false);
    final before = ctx.platform.searches;

    await tester.binding.delayed(const Duration(minutes: 1));

    expect(ctx.platform.searches, greaterThan(before));
    expect(tester.binding.hasScheduledFrame, isFalse);
    await ctx.finish();
  });

  testWidgets('a server that answers again is listed once', (tester) async {
    final ctx = await given(tester, nearby: [_home]);

    hideApp(tester);
    showApp(tester);
    await ctx.settle();

    expect(find.text('Living room'), findsOneWidget);
    await ctx.finish();
  });
}

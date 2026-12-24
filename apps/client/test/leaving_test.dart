import 'package:client/app.dart';
import 'package:client/components/item_card.dart';
import 'package:client/components/way_back.dart';
import 'package:client/platform/platform.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/settings/settings_view.dart';
import 'package:client/icons.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'music_server.dart';

const _phone = Size(390, 844);

void main() {
  /// Enough libraries for a home page that scrolls.
  final answers = {
    'GET /UserViews': newPage([
      for (var i = 0; i < 6; i++)
        {'Id': 'films$i', 'Name': 'Films $i', 'Type': 'CollectionFolder', 'CollectionType': 'movies'},
    ]),
  };

  final home = find.byType(HomeShell);

  /// The first row of the home page.
  double topOf(WidgetTester tester) => tester.getRect(find.byType(ItemCard).first).top;

  /// Whether the app wants the next Back, as the system was told last.
  bool? wantsBack;

  Future<TestContext> open(WidgetTester tester, {Size? phone = _phone, Size? window}) async {
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed)
      ..defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'SystemNavigator.setFrameworkHandlesBack') {
          wantsBack = call.arguments as bool;
        }
        return null;
      });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final ctx = TestContext(tester, {...songAnswers, ...answers});
    await ctx.start(phone: phone, window: window);
    return ctx;
  }

  Future<double> scroll(TestContext ctx) async {
    final top = topOf(ctx.tester);
    await ctx.fingers.pull(const Offset(200, 700), const Offset(200, 200));
    await ctx.settle();
    expect(topOf(ctx.tester), lessThan(top - 200));
    return top;
  }

  testWidgets('Back at the top of home leads out of a phone at once, and the music goes on', (tester) async {
    final ctx = await open(tester);
    await ctx.playSongs(1);
    await ctx.back();
    expect(home, findsOneWidget);
    expect(ctx.platform.exits, 0);

    await ctx.back();

    expect(ctx.platform.exits, 1);
    expect(ctx.session.player.isIdle, isFalse);
    expect(ctx.server.to('/Sessions/Playing/Stopped'), isEmpty);
    await ctx.finish();
  });

  testWidgets('further down, Back leads to the top of home before', (tester) async {
    final ctx = await open(tester);
    final top = await scroll(ctx);

    await ctx.back();
    expect(topOf(tester), top);
    expect(ctx.platform.exits, 0);
    await ctx.back();

    expect(ctx.platform.exits, 1);
    await ctx.finish();
  });

  testWidgets('from another place, Back leads home before', (tester) async {
    final ctx = await open(tester);
    await tester.ensureVisible(find.byIcon(AppIcons.settings));
    await ctx.settle();
    await ctx.fingers.tap(tester.getCenter(find.byIcon(AppIcons.settings)));
    await ctx.settle();
    expect(find.byType(SettingsView), findsOneWidget);

    await ctx.back();
    expect(find.byType(SettingsView), findsNothing);
    expect(ctx.platform.exits, 0);
    await ctx.back();

    expect(ctx.platform.exits, 1);
    await ctx.finish();
  });

  testWidgets('the system hears beforehand whether Back leads out', (tester) async {
    final ctx = await open(tester);
    expect(wantsBack, isFalse);

    await scroll(ctx);
    expect(wantsBack, isTrue);
    await ctx.back();
    expect(wantsBack, isFalse);
    Navigator.of(tester.element(home)).push(screenRoute<void>(const Placeholder())).ignore();
    await ctx.settle();
    expect(wantsBack, isTrue);
    await ctx.back();

    expect(wantsBack, isFalse);
    await ctx.finish();
  });

  testWidgets('the app wants every Back of a TV and of a computer', (tester) async {
    for (final window in [null, const Size(1280, 800)]) {
      final ctx = await open(tester, phone: null, window: window);
      expect(wantsBack, isTrue);
      await ctx.finish();
    }
  });

  testWidgets('Back does nothing at the top of home where it leads nowhere', (tester) async {
    final ctx = await open(tester);
    ctx.platform.backAtStart = BackAtStart.nothing;

    await ctx.back();

    expect(ctx.platform.exits, 0);
    expect(home, findsOneWidget);
    await ctx.finish();
  });

  testWidgets('holding the arrow ends at the top of home', (tester) async {
    final ctx = await open(tester);
    final top = await scroll(ctx);
    Navigator.of(tester.element(home)).push(screenRoute<void>(const Placeholder())).ignore();
    await ctx.settle();

    await ctx.fingers.hold(tester.getCenter(find.byType(BackArrow)));
    await ctx.settle();

    expect(find.byType(BackArrow), findsNothing);
    expect(topOf(tester), top);
    await ctx.finish();
  });
}

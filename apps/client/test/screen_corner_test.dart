import 'package:client/app.dart';
import 'package:client/components/button_row.dart';
import 'package:client/components/way_back.dart';
import 'package:client/constants.dart';
import 'package:client/icons.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/music/music_sign.dart';
import 'package:client/screens/music/now_playing_screen.dart';
import 'package:client/screens/settings/settings_view.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'music_server.dart';

void main() {
  group('the corner is back when what took it along', () {
    final scroll = ScrollController();
    final page = ValueNotifier<Widget>(const SizedBox());
    Widget newList(String name) => ListView(
      key: ValueKey(name),
      controller: scroll,
      children: [for (var i = 0; i < 40; i++) SizedBox(height: 100, child: Text('$name $i'))],
    );

    final changes = <String, void Function()>{
      'scrolls back': () => scroll.jumpTo(0),
      'is put back without scrolling': () => scroll.position.correctPixels(0),
      'makes way for another list': () => page.value = newList('second'),
      'makes way for something that never scrolls': () => page.value = const Text('Nothing here'),
    };
    for (final MapEntry(key: name, value: change) in changes.entries) {
      testWidgets(name, (tester) async {
        final ctx = TestContext(tester, const {});
        await ctx.start();
        page.value = newList('first');
        final screen = ValueListenableBuilder(valueListenable: page, builder: (_, page, _) => page);
        Navigator.of(tester.element(find.text('Home').first)).push(screenRoute<void>(screen)).ignore();
        await ctx.settle();
        double seen() => tester.widget<AnimatedOpacity>(find.byKey(const ValueKey('corner')).last).opacity;
        expect(seen(), 1);
        scroll.jumpTo(500);
        await ctx.settle();
        expect(seen(), 0);

        change();
        page.value is ListView ? tester.renderObject(find.byType(Viewport).last).markNeedsLayout() : null;
        await ctx.settle(scrollDuration);

        expect(seen(), 1);
        await ctx.finish();
      });
    }
  });

  group('on a phone, music that plays', () {
    /// Back on the first page after a song was put on there.
    Future<TestContext> listen(WidgetTester tester, {required Size phone, double textScale = 1}) async {
      final ctx = TestContext(tester, songAnswers);
      await ctx.start(phone: phone, textScale: textScale);
      await ctx.playSongs(1);
      await ctx.back();
      expect(find.byType(NowPlayingScreen), findsNothing);
      return ctx;
    }

    for (final (phone, textScale) in const [(Size(390, 844), 1.0), (Size(360, 640), 1.0), (Size(390, 844), 2.0)]) {
      testWidgets('leaves the places their room on $phone with texts of ${(100 * textScale).round()} %', (
        tester,
      ) async {
        final ctx = await listen(tester, phone: phone, textScale: textScale);

        final sign = tester.getRect(find.byType(MusicSign));
        expect(sign.right, lessThanOrEqualTo(phone.width));
        final places = tester.getRect(find.byType(ButtonRow).first);
        expect(places.right, lessThanOrEqualTo(sign.left));
        expect(places.width, greaterThan(phone.width * 0.7));
        for (final icon in [AppIcons.search, AppIcons.settings]) {
          await tester.ensureVisible(find.byIcon(icon));
          await ctx.settle();
          await ctx.fingers.tap(tester.getCenter(find.byIcon(icon)));
          await ctx.settle();
        }
        expect(find.byType(SettingsView), findsOneWidget);
        await ctx.finish();
      });
    }

    testWidgets('leaves the way back in sight', (tester) async {
      final ctx = await listen(tester, phone: const Size(360, 640));
      Navigator.of(tester.element(find.byType(HomeShell))).push(screenRoute<void>(const Placeholder())).ignore();
      await ctx.settle();

      final sign = tester.getRect(find.byType(MusicSign).hitTestable());
      expect(tester.getRect(find.byType(BackArrow)).right, lessThan(sign.left));
      await ctx.finish();
    });

    testWidgets('is named aloud and opened with a tap, although only its picture is there', (tester) async {
      final semantics = tester.ensureSemantics();
      final ctx = await listen(tester, phone: const Size(390, 844));
      expect(find.text('Song 1'), findsNothing);

      expect(find.semantics.byLabel('Song 1'), findsOne);
      await ctx.fingers.tap(tester.getCenter(find.byType(MusicSign)));
      await ctx.settle();

      expect(find.byType(NowPlayingScreen), findsOneWidget);
      semantics.dispose();
      await ctx.finish();
    });
  });
}

import 'package:client/app.dart';
import 'package:client/components/edges.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/components/tv_canvas.dart';
import 'package:client/components/way_back.dart';
import 'package:client/icons.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/player/live_graphs.dart';
import 'package:client/screens/player/playback_info.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

const _phone = Size(402, 874);

/// A notch at the top and a bar at the bottom.
const _bars = FakeViewPadding(top: 62, bottom: 34);

void main() {
  void push(TestContext ctx, Widget screen, {bool hasCorner = true}) => Navigator.of(
    ctx.tester.element(find.byType(HomeShell, skipOffstage: false)),
  ).push(screenRoute<void>(screen, hasCorner: hasCorner)).ignore();

  testWidgets('a canvas tells in its own units what the system has in front of it', (tester) async {
    tester.view
      ..physicalSize = const Size(960, 540)
      ..devicePixelRatio = 1
      ..viewPadding = const FakeViewPadding(top: 30, left: 6)
      ..viewInsets = const FakeViewPadding(bottom: 270);
    addTearDown(tester.view.reset);
    late MediaQueryData media;
    late Rect? windowButtons;

    await tester.pumpWidget(
      TvCanvas(
        windowButtons: const Rect.fromLTWH(3, 6, 90, 30),
        child: Builder(
          builder: (context) {
            media = MediaQuery.of(context);
            windowButtons = WindowButtons.of(context);
            return const SizedBox();
          },
        ),
      ),
    );

    expect(media.size, const Size(1280, 720));
    expect(media.viewPadding, const EdgeInsets.only(top: 40, left: 8));
    expect(media.viewInsets, const EdgeInsets.only(bottom: 360));
    expect(windowButtons, const Rect.fromLTWH(4, 8, 120, 40));
  });

  testWidgets('a page keeps clear of the bars of a phone, and follows when they change', (tester) async {
    final ctx = TestContext(tester, const {});
    tester.view.viewPadding = _bars;
    await ctx.start(window: _phone);
    late Size told;
    final page = Builder(
      builder: (context) {
        told = MediaQuery.sizeOf(context);
        return const Placeholder();
      },
    );
    push(ctx, page);
    await ctx.settle();
    final drawn = find.byType(Placeholder);
    // Its lists go on under the lower one.
    expect(tester.getRect(drawn), rectMoreOrLessEquals(const Rect.fromLTRB(0, 62, 402, 874)));
    expect(told, within(distance: 0.01, from: tester.renderObject<RenderBox>(drawn).size));
    expect(tester.getTopLeft(find.byType(BackArrow)).dy, greaterThan(62));

    tester.view.viewPadding = FakeViewPadding.zero;
    await ctx.settle();
    expect(tester.getRect(drawn), rectMoreOrLessEquals(Offset.zero & _phone));

    ctx.platform.windowButtons.value = const Rect.fromLTWH(0, 0, 90, 40);
    await ctx.settle();
    expect(tester.getRect(drawn), rectMoreOrLessEquals(const Rect.fromLTRB(0, 40, 402, 874)));
    await ctx.finish();
  });

  testWidgets('what fills the screen does so, and only its way back keeps clear', (tester) async {
    final ctx = TestContext(tester, const {});
    tester.view.viewPadding = const FakeViewPadding(left: 62, bottom: 21);
    await ctx.start(window: _phone.flipped);

    push(ctx, const Placeholder(), hasCorner: false);
    await ctx.settle();

    expect(tester.getRect(find.byType(Placeholder)), rectMoreOrLessEquals(Offset.zero & _phone.flipped));
    final arrow = BackArrow.placeIn(tester.element(find.byType(BackArrow)));
    expect(tester.getTopLeft(find.byType(BackArrow)), Offset(62 + arrow.start, arrow.top));
    await ctx.finish();
  });

  for (final (language, notch) in [
    (TextDirection.ltr, const FakeViewPadding(top: 20, left: 40, right: 62)),
    (TextDirection.rtl, const FakeViewPadding(top: 20, left: 62, right: 40)),
  ]) {
    testWidgets('a menu beside a notch keeps its room for words, ${language.name}', (tester) async {
      tester.view
        ..physicalSize = const Size(1280, 720)
        ..devicePixelRatio = 1
        ..viewPadding = notch;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        Directionality(
          textDirection: language,
          child: TvCanvas(
            child: Navigator(
              onGenerateRoute: (_) => PageRouteBuilder<void>(pageBuilder: (_, _, _) => const Placeholder()),
            ),
          ),
        ),
      );

      showPanel<void>(
        tester.element(find.byType(Placeholder)),
        title: null,
        builder: (_) => ListView(children: const [SizedBox(key: Key('words'), height: 40)]),
      ).ignore();
      await tester.pumpAndSettle();

      final words = tester.getRect(find.byKey(const Key('words')));
      expect(words.width, 460 - 48);
      expect(language == TextDirection.ltr ? 1280 - words.right : words.left, 62 + 24);
      expect(words.top, 20 + 44, reason: 'nothing gives way twice');
    });
  }

  for (final (phone, edges, part) in const [
    // Below the picture it stands on the page, without a box of its own.
    (Size(393, 852), EdgeInsets.only(top: 59, bottom: 34), LiveGraphs),
    (Size(852, 393), EdgeInsets.only(left: 59, right: 59, bottom: 21), DecoratedBox),
  ]) {
    testWidgets('the playback information is clear of the edges of $phone', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start(phone: phone, edges: edges);
      await ctx.play(newFilm(1));
      await ctx.fingers.tap(tester.getCenter(find.byIcon(AppIcons.more)));
      await ctx.settle();
      await ctx.choose('Playback information');
      // Where there is no room for both, it waits until the controls are gone.
      await ctx.settle(const Duration(seconds: 10));

      final box = find.descendant(of: find.byType(PlaybackInfo), matching: find.byType(part)).first;
      await tester.ensureVisible(box);
      await ctx.settle();
      final free = edges.deflateRect(Offset.zero & phone);
      expect(free.expandToInclude(tester.getRect(box)), free);
      await ctx.finish();
    });
  }

  testWidgets('the playback information on a tablet stands below what is at the head of the picture', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(phone: const Size(1180, 820), edges: const EdgeInsets.only(top: 24, bottom: 20));
    await ctx.play(newFilm(1));
    await ctx.fingers.tap(tester.getCenter(find.byIcon(AppIcons.more)));
    await ctx.settle();
    await ctx.choose('Playback information');
    await ctx.back();
    await ctx.settle(const Duration(seconds: 10));
    await ctx.fingers.tap(const Offset(200, 600));
    await ctx.settle();

    final arrow = tester.getRect(find.byType(BackArrow));
    double top() =>
        tester.getTopLeft(find.descendant(of: find.byType(PlaybackInfo), matching: find.byType(DecoratedBox)).first).dy;
    expect(top(), greaterThanOrEqualTo(arrow.bottom));
    final before = top();
    await ctx.settle(const Duration(seconds: 10));
    expect(find.byType(BackArrow), findsNothing);
    expect(top(), before);
    await ctx.finish();
  });

  testWidgets('a page on a TV fills it', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    push(ctx, DetailsScreen(card: BaseItemDto(newFilm(4))));
    await ctx.settle();

    expect(tester.getSize(find.byType(DetailsScreen)), const Size(1280, 720));
    await ctx.finish();
  });
}

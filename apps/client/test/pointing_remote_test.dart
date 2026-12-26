import 'package:client/components/item_card.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/components/row_ends.dart';
import 'package:client/components/tv_keyboard.dart';
import 'package:client/components/way_back.dart';
import 'package:client/constants.dart';
import 'package:client/i18n.dart';
import 'package:client/icons.dart';
import 'package:client/input/hands.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/live_tv/guide_mouse.dart';
import 'package:client/screens/player_controls.dart';
import 'package:client/screens/player_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'home_rows_test.dart' show newLibraries;
import 'home_view_test.dart' show highlighted;
import 'live_tv_server.dart' show LiveTvServer, digits, newChannel;
import 'test_mouse.dart';

/// A TV whose remote points at the screen, as those of LG do.
void main() {
  Finder card(String name) => find.byWidgetPredicate((widget) => widget is ItemCard && widget.item.name == name);

  bool hasControls() => find.byType(PlayerControls).evaluate().isNotEmpty;

  /// A library with a hundred films.
  Future<(TestContext, TestMouse)> open(WidgetTester tester) async {
    final ctx = TestContext(tester, const {});
    ctx.platform.isPointedAt = true;
    await ctx.start();
    await ctx.press([up, right, select]);
    return (ctx, TestMouse(ctx));
  }

  testWidgets('starts with the keys, and the highlight goes with the pointer from then on', (tester) async {
    final (ctx, pointer) = await open(tester);
    expect((highlighted(tester), pointer.isShown), ('Film 0', false));

    await pointer.pointAt(card('Film 4').hitTestable());
    expect((highlighted(tester), pointer.isShown), ('Film 4', true));
    expect(pointer.cursor, SystemMouseCursors.click);

    await ctx.press([left]);
    expect((highlighted(tester), pointer.isShown), ('Film 3', false));
    expect(pointer.cursor, SystemMouseCursors.none);
    await ctx.finish();
  });

  testWidgets('a press opens the page of a title, wherever on its card that was', (tester) async {
    final (ctx, pointer) = await open(tester);
    await pointer.click(card('Film 4').hitTestable());

    expect(find.byType(DetailsScreen), findsOneWidget);
    expect(find.byType(PlayerScreen), findsNothing);
    expect(find.byType(BackArrow), findsNothing);

    await ctx.back();
    expect(find.byType(DetailsScreen), findsNothing);
    expect(card('Film 4').hitTestable(), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('holding the button down opens the menu of a title, as with the keys', (tester) async {
    final (ctx, pointer) = await open(tester);
    final hand = await pointer.hold(tester.getCenter(card('Film 4').hitTestable()));
    await ctx.settle(const Duration(seconds: 1));
    await hand.release();

    expect(find.byWidgetPredicate((widget) => widget is OptionList), findsOneWidget);
    expect(find.byType(DetailsScreen), findsNothing);
    await ctx.finish();
  });

  testWidgets('the wheel scrolls the page without a bar beside it', (tester) async {
    final (ctx, pointer) = await open(tester);
    final row = card('Film 1').hitTestable();
    final before = tester.getTopLeft(row.first).dy;
    await pointer.pointAt(row);
    await pointer.scroll(200);

    expect(tester.getTopLeft(card('Film 1').first).dy, lessThan(before));
    expect(find.byType(RawScrollbar), findsNothing);
    await ctx.finish();
  });

  testWidgets('types on the keyboard of the app', (tester) async {
    final (ctx, pointer) = await open(tester);
    await pointer.click(find.byIcon(AppIcons.search));
    expect(find.byType(TvKeyboard), findsOneWidget);
    await pointer.click(find.descendant(of: find.byType(TvKeyboard), matching: find.text('k')));
    await pointer.click(find.descendant(of: find.byType(TvKeyboard), matching: find.text('o')));

    expect(find.text('ko'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('the keys go on from the letter that somebody pointed at', (tester) async {
    final (ctx, pointer) = await open(tester);
    await pointer.click(find.byIcon(AppIcons.search));
    await pointer.pointAt(find.descendant(of: find.byType(TvKeyboard), matching: find.text('k')));
    await ctx.press([select, right, select]);

    expect(find.text('kl'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('chooses between two channels of one number', (tester) async {
    final server = LiveTvServer(tester);
    server.context.platform.isPointedAt = true;
    server.context.server.answers['GET /LiveTv/Channels'] = newPage([
      for (final number in [1, 2, 3]) newChannel(number, extra: {if (number == 3) 'ChannelNumber': '2'}),
    ]);
    final ctx = await server.open();
    await ctx.press(digits('2'));
    await TestMouse(ctx).pointAt(find.text('Channel 3').last);
    await ctx.press([select]);
    await ctx.settle();

    expect(find.text('Show 3-0'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('leaves nothing to mark or to collect', (tester) async {
    final (ctx, _) = await open(tester);
    final context = tester.element(card('Film 1'));

    expect(Hands.of(context), isNotNull);
    expect(Hands.near(context), isNull);
    await ctx.finish();
  });

  testWidgets('answers the question at the end', (tester) async {
    final (ctx, pointer) = await open(tester);
    await pointer.click(find.text(t('home')));
    await ctx.back();
    expect(find.text(t('exit')), findsOneWidget);

    await pointer.click(find.text(t('stay')));
    expect(find.text(t('exit')), findsNothing);
    await ctx.finish();
  });

  testWidgets('shows the controls of a film and pauses it, and both go again', (tester) async {
    final (ctx, pointer) = await open(tester);
    await ctx.play(newFilm(1));
    await ctx.settle(controlsTimeout);
    expect(hasControls(), isFalse);

    const picture = Offset(600, 200);
    await pointer.moveTo(picture);
    expect((hasControls(), pointer.isShown), (true, true));
    expect(find.byType(BackArrow), findsNothing);
    await pointer.press();
    expect(ctx.session.player.playback.state.value.phase, PlaybackPhase.paused);
    await pointer.press();
    expect(ctx.session.player.playback.state.value.phase, PlaybackPhase.playing);

    await ctx.settle(controlsTimeout);
    expect((hasControls(), pointer.isShown), (false, false));
    expect(pointer.cursor, SystemMouseCursors.none);
    await ctx.finish();
  });

  testWidgets('a row that goes on has an arrow at its end only while somebody points', (tester) async {
    final ctx = TestContext(tester, newLibraries(12));
    ctx.platform.isPointedAt = true;
    await ctx.start();
    final pointer = TestMouse(ctx);
    final arrow = find.descendant(of: find.byType(RowEnds), matching: find.byIcon(AppIcons.arrowRight));
    expect(arrow, findsNothing);

    await pointer.pointAt(find.text('Home'));
    await pointer.click(arrow);
    expect(find.text('Library 12').hitTestable(), findsOneWidget);

    await ctx.press([down]);
    expect(find.byIcon(AppIcons.arrowLeft), findsNothing);
    await ctx.finish();
  });

  testWidgets('the guide has arrows for the time only while somebody points', (tester) async {
    final server = LiveTvServer(tester);
    server.context.platform.isPointedAt = true;
    final ctx = await server.open();
    final pointer = TestMouse(ctx);
    expect(find.byType(GuideArrow), findsNothing);

    await pointer.moveTo(tester.view.physicalSize.center(Offset.zero) / tester.view.devicePixelRatio);
    expect(find.byType(GuideArrow), findsNWidgets(2));

    await ctx.press([down]);
    expect(find.byType(GuideArrow), findsNothing);
    await ctx.finish();
  });
}

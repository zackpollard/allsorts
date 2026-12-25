import 'package:client/components/hand_button.dart';
import 'package:client/components/item_card.dart';
import 'package:client/components/item_heading.dart';
import 'package:client/components/picture_card.dart';
import 'package:client/components/pressable.dart';
import 'package:client/components/shelf_row.dart';
import 'package:client/constants.dart';
import 'package:client/input/hands.dart';
import 'package:client/platform/platform.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/item_list_view.dart';
import 'package:client/theme.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'discover_server.dart';
import 'harness.dart';
import 'home_rows_test.dart' show newLibraries;
import 'home_view_test.dart' show highlighted;
import 'seerr_server.dart';
import 'test_mouse.dart';

const _tablet = Size(1180, 820);

/// Where nothing is to be pressed.
const _margin = Offset(5, 400);

void main() {
  Finder card(String name) => find.byWidgetPredicate((widget) => widget is ItemCard && widget.item.name == name);

  Future<TestContext> openHome(WidgetTester tester) async {
    // Of series, and with nothing begun, so that the rows are all there is.
    final ctx = TestContext(tester, {...newLibraries(3, type: 'tvshows'), 'GET /UserItems/Resume': newPage(const [])});
    await ctx.start(phone: _tablet);
    return ctx;
  }

  Hand handOf(TestContext ctx) => ctx.services.hands!.inUse.value;

  /// One key, as it comes, see [TestContext.press].
  Future<void> press(TestContext ctx, LogicalKeyboardKey key) async {
    await sendKey(ctx.tester, key);
    await ctx.settle();
  }

  Color? colourOf(WidgetTester tester, Finder text) => tester.widget<Text>(text).style?.color;

  /// Below the picture. A picture that is missing has the name in its place.
  Finder titleOf(String name) => find.descendant(of: card(name).first, matching: find.text(name)).last;

  group('until the first press', () {
    for (final (name, AtHand atHand, hand) in [
      ('a phone goes by fingers', inHand, Hand.finger),
      ('so does a tablet with a keyboard and a mouse', (touch: true, pointer: true, keyboard: true), Hand.finger),
      ('a computer goes by its mouse', onDesk, Hand.mouse),
      ('one without a mouse goes by its keys', (touch: false, pointer: false, keyboard: true), Hand.keys),
    ]) {
      test(name, () => expect(Hands(atHand).inUse.value, hand));
    }
  });

  testWidgets('a TV has only keys, and nothing goes along with anything else', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();

    expect(ctx.services.hands, isNull);
    expect(highlighted(tester), 'Film 1');
    await ctx.finish();
  });

  testWidgets('nothing is highlighted for a finger, and all names are bright', (tester) async {
    final ctx = await openHome(tester);

    expect(highlighted(tester), isNull);
    expect(colourOf(tester, titleOf('Film 2')), Palette.text);
    expect(tester.widgetList<ShelfTitle>(find.byType(ShelfTitle)).any((title) => title.isActive), isFalse);
    expect(
      colourOf(tester, find.descendant(of: find.byType(ShelfTitle), matching: find.byType(Text)).first),
      Palette.text,
    );
    await ctx.finish();
  });

  testWidgets('the highlight goes with a finger, and is where the finger was with the next key', (tester) async {
    final ctx = await openHome(tester);
    await press(ctx, down);
    expect((handOf(ctx), highlighted(tester)), (Hand.keys, 'Film 1'));
    expect(colourOf(tester, titleOf('Film 2')), Palette.textMuted);
    await ctx.press([down, right]);
    expect(highlighted(tester), 'Film 2');

    await ctx.fingers.tap(tester.getCenter(card('Film 3').hitTestable().first));
    await ctx.settle();
    expect(find.byType(DetailsScreen), findsOneWidget);
    await ctx.back();
    expect((handOf(ctx), highlighted(tester)), (Hand.finger, null));

    await press(ctx, left);
    expect(highlighted(tester), 'Film 3');
    await press(ctx, left);
    expect(highlighted(tester), 'Film 2');
    await ctx.fingers.tap(_margin);
    await ctx.settle();
    expect(highlighted(tester), isNull);
    await ctx.finish();
  });

  testWidgets('a key that presses what nobody saw only shows it, however long it is held', (tester) async {
    final ctx = await openHome(tester);

    await ctx.hold(enterKey);

    expect(highlighted(tester), 'Film 1');
    expect(find.byType(DetailsScreen), findsNothing);
    expect(find.text('Go to Film 1'), findsNothing);
    await press(ctx, enterKey);
    expect(find.byType(DetailsScreen), findsOneWidget);
    await ctx.finish();
  });

  for (final (name, key) in [
    ('for the volume', LogicalKeyboardKey.audioVolumeUp),
    ('for playing', LogicalKeyboardKey.mediaPlayPause),
    ('that are held with others', LogicalKeyboardKey.shiftLeft),
  ]) {
    testWidgets('keys $name are no sign that someone goes by keys', (tester) async {
      final ctx = await openHome(tester);

      await press(ctx, key);

      expect((handOf(ctx), highlighted(tester)), (Hand.finger, null));
      await ctx.finish();
    });
  }

  testWidgets('a mouse brings the highlight to what it points at, and a finger takes it away', (tester) async {
    final ctx = await openHome(tester);
    final mouse = TestMouse(ctx);

    await mouse.pointAt(card('Film 4').hitTestable());
    expect((handOf(ctx), highlighted(tester)), (Hand.mouse, 'Film 4'));

    await ctx.fingers.pull(const Offset(600, 700), const Offset(600, 650));
    await ctx.settle();
    expect((handOf(ctx), highlighted(tester)), (Hand.finger, null));
    await ctx.finish();
  });

  for (final (name, use) in [
    ('a key', (TestContext ctx) => ctx.press([up])),
    ('the mouse', (TestContext ctx) => TestMouse(ctx).moveTo(_margin)),
  ]) {
    testWidgets('the first finger after $name has as much room as any other', (tester) async {
      final ctx = await openHome(tester);
      await use(ctx);
      expect(handOf(ctx), isNot(Hand.finger));

      final library = find.ancestor(of: find.text('Library 1').first, matching: find.byType(Pressable)).first;
      await ctx.fingers.tap(tester.getRect(library).bottomCenter + const Offset(0, 2));
      await ctx.settle();

      expect(find.byType(ItemListView).hitTestable(), findsOneWidget);
      await ctx.finish();
    });
  }

  testWidgets('a keyboard that is connected or taken away leaves the page as it is', (tester) async {
    final ctx = await openHome(tester);
    await ctx.fingers.pull(const Offset(600, 700), const Offset(600, 400));
    await ctx.settle();
    double offset() => Scrollable.of(tester.element(card('Film 1').first), axis: Axis.vertical).position.pixels;
    final before = offset();
    expect(before, greaterThan(0));

    ctx.platform.atHand.value = (touch: true, pointer: true, keyboard: true);
    await ctx.settle();
    expect((offset(), highlighted(tester)), (before, null));
    await press(ctx, down);
    expect(highlighted(tester), isNotNull);
    ctx.platform.atHand.value = inHand;
    await ctx.settle();
    expect(highlighted(tester), isNotNull);

    await ctx.fingers.tap(_margin);
    await ctx.settle();
    expect(highlighted(tester), isNull);
    await ctx.finish();
  });

  testWidgets('what stands above the rows stays as it is while fingers pull them', (tester) async {
    final ctx = TestContext(tester, DiscoverServer(const []).answers);
    await ctx.connectSeerr();
    // Phones and tablets have nothing there. A computer never says that its screen can be touched.
    await ctx.start(window: const Size(1280, 800));
    await ctx.openPlace('Discover');
    ctx.services.hands!.useFinger();
    await ctx.settle();
    String? head() => tester.widget<ItemHeading>(find.byType(ItemHeading)).item.name;
    expect(head(), 'Outside 500');

    await ctx.fingers.throwAcross(tester.getCenter(card('Outside 501').first), const Offset(20, 500));
    await ctx.settle();

    expect(head(), 'Outside 500');
    await ctx.press([right]);
    expect(head(), highlighted(tester));
    expect(head(), isNot('Outside 500'));
    await ctx.finish();
  });

  testWidgets('going over cards with fingers in use builds none anew', (tester) async {
    final ctx = await openHome(tester);

    expect(await countBuilt<PictureCard>(() => ctx.fingers.tap(_margin)), 0);
    await ctx.finish();
  });

  for (final (name, use, isLeft) in [
    ('leaves a page at once after a finger', (TestContext ctx) => ctx.fingers.tap(_margin), true),
    ('goes to the bar first after a key', (TestContext ctx) => ctx.press([down]), false),
  ]) {
    testWidgets('Back $name', (tester) async {
      final ctx = await openHome(tester);
      await ctx.fingers.tap(tester.getCenter(find.text('Library 1').first));
      await ctx.settle();
      expect(find.byType(ItemListView).hitTestable(), findsOneWidget);
      await use(ctx);

      await ctx.back();

      expect(find.byType(ItemListView).hitTestable(), isLeft ? findsNothing : findsOneWidget);
      await ctx.finish();
    });
  }

  group('over a video', () {
    bool hasControls() => find.byType(HandButton).evaluate().isNotEmpty;

    Future<TestContext> play(WidgetTester tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start(phone: _tablet);
      await ctx.play(newFilm(1));
      await ctx.settle(controlsTimeout * 1.5);
      expect(hasControls(), isFalse);
      return ctx;
    }

    testWidgets('a tap shows the controls and hides them, and the video goes on', (tester) async {
      final ctx = await play(tester);
      const picture = Offset(590, 300);

      await ctx.fingers.tap(picture);
      await ctx.settle();
      expect(hasControls(), isTrue);
      await ctx.fingers.tap(picture);
      await ctx.settle();
      expect(hasControls(), isFalse);
      expect(ctx.session.player.playback.state.value.phase, PlaybackPhase.playing);
      await ctx.finish();
    });

    testWidgets('they stay for as long as fingers use them', (tester) async {
      final ctx = await play(tester);
      await ctx.fingers.tap(const Offset(590, 300));
      for (var i = 0; i < 3; i++) {
        await ctx.settle(controlsTimeout - const Duration(seconds: 2));
        await ctx.fingers.pull(const Offset(590, 300), const Offset(590, 340));
        await ctx.settle();
      }
      expect(hasControls(), isTrue);
      await ctx.finish();
    });

    testWidgets('the first key does what it is for, because nothing there is highlighted', (tester) async {
      final ctx = await play(tester);

      await press(ctx, enterKey);

      expect(ctx.session.player.playback.state.value.phase, PlaybackPhase.paused);
      await ctx.finish();
    });
  });
}

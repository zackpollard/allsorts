import 'package:client/app.dart';
import 'package:client/components/button_row.dart';
import 'package:client/components/edges.dart';
import 'package:client/components/lower_edge.dart';
import 'package:client/components/places_bar.dart';
import 'package:client/components/playing_strip.dart';
import 'package:client/components/pressable.dart';
import 'package:client/components/room.dart';
import 'package:client/components/toasts.dart';
import 'package:client/icons.dart';
import 'package:client/input/remote.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fingers.dart';
import 'harness.dart';

const _phone = Size(390, 844);
const _upright = EdgeInsets.only(top: 47, bottom: 34);
const _lying = EdgeInsets.only(left: 59, right: 59, bottom: 21);
const _names = ['Home', 'Libraries', 'Live TV', 'Search', 'Robin'];

/// What is told what was pressed.
class _Layers {
  final pressed = <String>[];
  final hasPlaces = ValueNotifier(true);
  final hasStrip = ValueNotifier(true);

  /// How high what the page has at its foot is. None at 0.
  final foot = ValueNotifier(0.0);
  final isShown = ValueNotifier(true);
  final hasPage = ValueNotifier(true);

  late double lower;
  late double start;

  Widget _buildPlaces() => PlacesBar(
    places: [
      for (final name in _names)
        BarPlace(
          label: name,
          icon: AppIcons.home,
          isOpen: name == 'Libraries',
          onSelect: () => pressed.add(name),
          onHold: name == 'Live TV' ? () => pressed.add('hold $name') : null,
        ),
    ],
  );

  Widget _buildStrip() => PlayingStrip(
    picture: const Placeholder(),
    title: 'First Light',
    text: 'Low Tide',
    onOpen: () => pressed.add('open'),
    actions: [
      StripAction(label: 'Pause', icon: AppIcons.pause, onSelect: () => pressed.add('pause')),
      const StripAction(label: 'Next', icon: AppIcons.next, onSelect: null),
    ],
  );

  Widget _buildPage() => RemoteArea(
    isAutofocused: true,
    onPress: (_) => false,
    child: Pressable(onPress: () => pressed.add('page'), child: const SizedBox.expand()),
  );

  Widget? _buildFoot() => foot.value == 0
      ? null
      : SizedBox(
          height: foot.value,
          child: ButtonRow(
            actions: [RowAction(label: 'Undo', onSelect: () => pressed.add('undo'))],
          ),
        );

  Widget build() => ListenableBuilder(
    listenable: Listenable.merge([hasPlaces, hasStrip, foot, isShown, hasPage]),
    builder: (context, _) => LowerEdge(
      places: hasPlaces.value ? _buildPlaces() : null,
      strip: hasStrip.value ? _buildStrip() : null,
      child: Builder(
        builder: (context) {
          lower = WithinEdges.lowerOf(context);
          start = Room.marginsOf(context).start;
          return TickerMode(
            enabled: isShown.value,
            child: hasPage.value ? AtLowerEdge(foot: _buildFoot(), child: _buildPage()) : _buildPage(),
          );
        },
      ),
    ),
  );
}

void main() {
  Future<(TestContext, _Layers)> open(
    WidgetTester tester, {
    Size phone = _phone,
    EdgeInsets edges = _upright,
    double textScale = 1,
    bool hasPlaces = true,
    bool hasStrip = true,
  }) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(phone: phone, edges: edges, textScale: textScale);
    final layers = _Layers();
    layers.hasPlaces.value = hasPlaces;
    layers.hasStrip.value = hasStrip;
    Navigator.of(
      tester.element(find.byType(HomeShell)),
    ).push(screenRoute<void>(layers.build(), hasCorner: false)).ignore();
    await ctx.settle();
    return (ctx, layers);
  }

  final strip = find.byType(PlayingStrip);
  final places = find.byType(PlacesBar);

  group('from below come what the system has, the places and what plays', () {
    for (final (name, phone, edges, hasPlaces, hasStrip, bar, stripPlace) in [
      ('a phone', _phone, _upright, true, true, _boxOf(0, 746, 390, 810), _boxOf(8, 684, 382, 742)),
      ('a phone in silence', _phone, _upright, true, false, _boxOf(0, 746, 390, 810), null),
      ('a page of its own', _phone, _upright, false, true, null, _boxOf(8, 746, 382, 804)),
      ('a tablet', const Size(820, 1180), _upright, false, true, null, _boxOf(50, 1076, 770, 1140)),
      ('a small tablet', const Size(700, 1000), _upright, false, true, null, _boxOf(16, 896, 684, 960)),
      (
        'a phone on its side',
        const Size(844, 390),
        _lying,
        true,
        true,
        _boxOf(59, 0, 135, 369),
        _boxOf(433, 313, 773, 367),
      ),
    ]) {
      testWidgets('on $name', (tester) async {
        final (ctx, layers) = await open(tester, phone: phone, edges: edges, hasPlaces: hasPlaces, hasStrip: hasStrip);
        final room = Room.on(phone);

        expect(bar == null ? places : tester.getRect(places), bar ?? findsNothing);
        expect(stripPlace == null ? strip : tester.getRect(strip), stripPlace ?? findsNothing);
        final top = stripPlace?.top ?? bar!.top;
        expect(layers.lower, phone.height - top);
        expect(layers.start, edges.left + room.margin + (room.isLow ? Room.column : 0));
        expectTargets(tester);
        await ctx.finish();
      });
    }

    testWidgets('with nothing there a page has all of it', (tester) async {
      final (ctx, layers) = await open(tester, hasPlaces: false, hasStrip: false);

      expect(layers.lower, _upright.bottom);
      expect(find.byType(EdgeFade), findsNothing);
      await ctx.finish();
    });

    for (final zoom in [100, 150]) {
      testWidgets('a page goes out behind buttons of the system, at $zoom %', (tester) async {
        const edges = EdgeInsets.only(top: 24, bottom: 48);
        final (ctx, _) = await open(tester, edges: edges, hasPlaces: false, hasStrip: false);
        ctx.session.preferences.zoom.value = zoom;
        await ctx.settle();

        final place = tester.getRect(find.byType(EdgeFade));
        expect(place.bottom, moreOrLessEquals(_phone.height));
        expect(place.height, greaterThan(edges.bottom));
        await ctx.finish();
      });
    }
  });

  testWidgets('a page keeps what it has when a strip comes and goes, and when the phone is turned', (tester) async {
    final (ctx, layers) = await open(tester, hasStrip: false);
    final page = tester.state(find.byWidgetPredicate((widget) => widget is RemoteArea && widget.isAutofocused).last);

    for (final change in [
      () => layers.hasStrip.value = true,
      () => layers.hasPlaces.value = false,
      () => tester.view.physicalSize = _phone.flipped,
      () => layers.hasStrip.value = false,
    ]) {
      change();
      await ctx.settle();
      expect(tester.stateList(find.byType(RemoteArea)), contains(page));
    }
    await ctx.finish();
  });

  testWidgets('five words fit the smallest phone with the largest texts', (tester) async {
    final (ctx, _) = await open(tester, phone: const Size(320, 640), textScale: 2);

    for (final name in _names) {
      expect(tester.renderObject<RenderBox>(find.text(name)).size.width, lessThan(60));
      expect(_isCut(tester, name), isFalse, reason: name);
    }
    for (final line in ['First Light', 'Low Tide']) {
      final box = tester.getRect(find.text(line));
      expect(tester.getRect(strip).expandToInclude(box), tester.getRect(strip), reason: line);
    }
    await ctx.finish();
  });

  testWidgets('a finger reaches the places, the buttons and the page beside them', (tester) async {
    final (ctx, layers) = await open(tester);

    await ctx.fingers.tap(tester.getCenter(find.text('Search')));
    await ctx.settle();
    // At the very edge of the screen as well.
    await ctx.fingers.tap(const Offset(385, 740));
    await ctx.settle();
    await ctx.fingers.hold(tester.getCenter(find.text('Live TV')));
    await ctx.settle();
    await ctx.fingers.tap(tester.getCenter(find.byIcon(AppIcons.pause)));
    await ctx.settle();
    await ctx.fingers.tap(tester.getCenter(find.byIcon(AppIcons.next)));
    await ctx.settle();
    await ctx.fingers.tap(tester.getCenter(find.text('First Light')));
    await ctx.settle();

    expect(layers.pressed, ['Search', 'page', 'hold Live TV', 'pause', 'open']);
    await ctx.finish();
  });

  group('a strip opens', () {
    const place = Offset(100, 710);
    for (final (name, move, isOpen) in <(String, Future<void> Function(TestContext), bool)>[
      ('when it is pulled up', (ctx) => ctx.fingers.pull(place, place - const Offset(0, 60)), true),
      ('when it is thrown up', (ctx) => ctx.fingers.throwAcross(place, place - const Offset(0, 40)), true),
      ('not with a small move', (ctx) => ctx.fingers.pull(place, place - const Offset(0, 22)), false),
      ('not when it is pulled aside', (ctx) => ctx.fingers.pull(place, place + const Offset(150, 0)), false),
      ('not when it is pulled down', (ctx) => ctx.fingers.pull(place, place + const Offset(0, 60)), false),
    ]) {
      testWidgets(name, (tester) async {
        final (ctx, layers) = await open(tester);

        await move(ctx);
        await ctx.settle();

        expect(layers.pressed, isOpen ? ['open'] : isEmpty);
        await ctx.finish();
      });
    }
  });

  group('what a page has at its foot for a while', () {
    final foot = find.byKey(const ValueKey('foot'));

    testWidgets('stands above all else that is there, and in front of where the page goes out', (tester) async {
      final (ctx, layers) = await open(tester);
      final before = layers.lower;

      layers.foot.value = 60;
      await ctx.settle();

      expect(tester.getRect(foot).bottom, lessThan(tester.getRect(strip).top));
      expect(layers.lower, before + 60 + 6);
      final layersInFront = tester.widget<Stack>(find.ancestor(of: foot, matching: find.byType(Stack)).first).children;
      final fade = layersInFront.indexWhere((layer) => layer is Positioned && layer.child is EdgeFade);
      expect(fade, greaterThan(0));
      expect(layersInFront.indexWhere((layer) => layer.key == const ValueKey('foot')), greaterThan(fade));
      await ctx.fingers.tap(tester.getCenter(find.text('Undo')));
      expect(layers.pressed, ['undo']);
      await ctx.finish();
    });

    testWidgets('follows its height, and messages stand above it', (tester) async {
      final (ctx, layers) = await open(tester);
      layers.foot.value = 60;
      await ctx.settle();
      ctx.services.toasts.show(const Toast('Done'));
      await ctx.settle();

      layers.foot.value = 120;
      await ctx.settle();

      expect(tester.getSize(foot).height, 120);
      expect(tester.getRect(find.text('Done')).bottom, lessThan(tester.getRect(foot).top));
      layers.foot.value = 0;
      await ctx.settle();
      expect(foot, findsNothing);
      await ctx.finish();
    });

    testWidgets('is there only while the page is in front', (tester) async {
      final (ctx, layers) = await open(tester);
      final before = layers.lower;
      layers.foot.value = 60;
      await ctx.settle();

      layers.isShown.value = false;
      await ctx.settle();
      expect((foot.evaluate().length, layers.lower), (0, before));
      layers.isShown.value = true;
      await ctx.settle();
      expect(foot, findsOneWidget);

      layers.hasPage.value = false;
      await ctx.settle();
      expect((foot.evaluate().length, layers.lower), (0, before));
      await ctx.finish();
    });

    testWidgets('is the first that keys get to, and they go back to the page with it', (tester) async {
      final (ctx, layers) = await open(tester);
      layers.foot.value = 60;
      await ctx.settle();

      await ctx.press([down, select, down, select, up, up, down, select]);
      expect(layers.pressed, ['undo', 'open', 'undo']);
      layers.foot.value = 0;
      await ctx.settle();

      final focused = FocusManager.instance.primaryFocus!.context!;
      expect(focused.findAncestorWidgetOfExactType<AtLowerEdge>(), isNotNull);
      await ctx.finish();
    });
  });

  group('keys', () {
    bool isOnPage() =>
        FocusManager.instance.primaryFocus!.context!.findAncestorWidgetOfExactType<PlacesBar>() == null &&
        FocusManager.instance.primaryFocus!.context!.findAncestorWidgetOfExactType<PlayingStrip>() == null;

    testWidgets('go down to the strip and the places, and up again', (tester) async {
      final (ctx, layers) = await open(tester);
      expect(isOnPage(), isTrue);

      await ctx.press([down, right, select, left, select]);
      expect(layers.pressed, ['pause', 'open']);
      // They begin at the place that is open.
      await ctx.press([down, select, right, select]);
      expect(layers.pressed.sublist(2), ['Libraries', 'Live TV']);
      await ctx.press([up, up]);

      expect(isOnPage(), isTrue);
      await ctx.finish();
    });

    testWidgets('go aside to the places where these stand at the start', (tester) async {
      final (ctx, layers) = await open(tester, phone: _phone.flipped, edges: _lying);

      await ctx.press([left, down, select, up, up, select, right]);
      expect(layers.pressed, ['Live TV', 'Home']);
      expect(isOnPage(), isTrue);
      await ctx.press([down, select, left, select, right, select]);

      expect(layers.pressed.sublist(2), ['open', 'Libraries', 'open']);
      await ctx.finish();
    });

    testWidgets('leave them with Back, and the page only then', (tester) async {
      final (ctx, _) = await open(tester);
      await ctx.press([down, down]);
      expect(isOnPage(), isFalse);

      await ctx.back();
      expect((isOnPage(), strip.evaluate().length), (false, 1));
      await ctx.back();
      expect((isOnPage(), strip.evaluate().length), (true, 1));
      await ctx.back();

      expect(strip, findsNothing);
      await ctx.finish();
    });

    testWidgets('are on the page again when the strip they were on goes', (tester) async {
      final (ctx, layers) = await open(tester);
      await ctx.press([down]);

      layers.hasStrip.value = false;
      await ctx.settle();

      expect(isOnPage(), isTrue);
      await ctx.press([down, select]);
      expect(layers.pressed, ['Libraries']);
      await ctx.finish();
    });

    testWidgets('show where they are, and no longer once a finger is used', (tester) async {
      final (ctx, layers) = await open(tester);
      final lit = find.byWidgetPredicate(
        (widget) =>
            widget is Container && (widget.color ?? (widget.decoration as BoxDecoration?)?.color) == Palette.focus,
      );
      await ctx.press([down]);
      expect(lit, findsOneWidget);

      for (final name in ['First Light', 'Home']) {
        await ctx.fingers.tap(tester.getCenter(find.text(name)));
        await ctx.settle();
        expect(lit, findsNothing);
      }

      expect(layers.pressed, ['open', 'Home']);
      await ctx.press([right]);
      expect(lit, findsOneWidget);
      await ctx.finish();
    });

    testWidgets('that are held stop at the end of the page', (tester) async {
      final (ctx, _) = await open(tester);

      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      await ctx.settle();

      expect(isOnPage(), isTrue);
      await ctx.finish();
    });
  });

  group('a message stands', () {
    Rect boxOf(WidgetTester tester) =>
        tester.getRect(find.ancestor(of: find.text('Saved'), matching: find.byType(Container)).first);

    testWidgets('above the strip, and at the edge where a video covers it', (tester) async {
      final (ctx, layers) = await open(tester);
      ctx.services.toasts.show(const Toast('Saved', duration: Duration(minutes: 1)));
      await ctx.settle();
      expect(boxOf(tester).bottom, 684 - 12);
      layers.hasStrip.value = false;
      await ctx.settle();
      expect(boxOf(tester).bottom, 746 - 12);

      final navigator = Navigator.of(tester.element(places))
        ..push(screenRoute<void>(const Placeholder(), hasCorner: false)).ignore();
      await ctx.settle();
      expect(boxOf(tester).bottom, 844 - 34 - 12);
      navigator.pop();
      await ctx.settle();

      expect(boxOf(tester).bottom, 746 - 12);
      navigator.pop();
      layers.hasPlaces.value = false;
      await ctx.settle();
      // The first page has places of its own.
      expect(boxOf(tester).bottom, 746 - 12);
      await ctx.finish();
    });

    testWidgets('in the corner of a tablet, where a strip does not reach', (tester) async {
      final (ctx, _) = await open(tester, phone: const Size(820, 1180));

      ctx.services.toasts.show(const Toast('Saved'));
      await ctx.settle();

      expect(boxOf(tester).topRight, const Offset(820 - 32, 47 + 32));
      await ctx.finish();
    });

    testWidgets('above the keyboard', (tester) async {
      final (ctx, _) = await open(tester);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);

      ctx.services.toasts.show(const Toast('Saved'));
      await ctx.settle();

      expect(boxOf(tester).bottom, 844 - 300 - 12);
      await ctx.finish();
    });
  });
}

Rect _boxOf(double left, double top, double right, double bottom) => Rect.fromLTRB(left, top, right, bottom);

bool _isCut(WidgetTester tester, String text) => tester
    .renderObject<RenderParagraph>(find.descendant(of: find.text(text), matching: find.byType(RichText)))
    .didExceedMaxLines;

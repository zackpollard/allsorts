import 'package:client/components/button_row.dart';
import 'package:client/components/button_tiles.dart';
import 'package:client/components/row_list.dart';
import 'package:client/components/spinner.dart';
import 'package:client/constants.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/open_item.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import 'harness.dart';

const _phone = Size(390, 844);
const _edges = EdgeInsets.only(top: 47, bottom: 34);
const _playlist = <String, Object?>{'Id': 'list', 'Name': 'Sunday', 'Type': 'Playlist'};

/// Opens a playlist with [count] films, by a finger or on a TV.
Future<TestContext> _open(
  WidgetTester tester, {
  int count = 40,
  Size? phone,
  Size? window,
  double textScale = 1,
  Map<String, Object?> answers = const {},
}) async {
  final ctx = TestContext(tester, {
    'GET /Items/list': _playlist,
    'GET /Playlists/list/Items': (ApiRequest request) {
      final start = int.parse(request.uri.queryParameters['startIndex'] ?? '0');
      final limit = int.parse(request.uri.queryParameters['limit'] ?? '100');
      return newPage([for (var i = start; i < count && i < start + limit; i++) newFilm(i + 1)], total: count);
    },
    ...answers,
  });
  await ctx.start(phone: phone, window: window, edges: phone == null ? EdgeInsets.zero : _edges, textScale: textScale);
  final home = tester.element(find.byType(HomeShell));
  Navigator.of(home).push(pageOf(home, const BaseItemDto(_playlist))).ignore();
  await ctx.settle();
  return ctx;
}

String? _focused(WidgetTester tester) =>
    tester.widgetList<PictureRow>(find.byType(PictureRow)).where((row) => row.isFocused).singleOrNull?.title;

Rect _rowOf(WidgetTester tester, int film) => tester.getRect(find.widgetWithText(PictureRow, 'Film $film'));

void main() {
  for (final (width, isBeside) in [(1115.0, false), (1116.0, true), (1280.0, true), (820.0, false)]) {
    testWidgets('at $width what the list belongs to is ${isBeside ? 'beside' : 'above'} it', (tester) async {
      final ctx = await _open(tester, window: Size(width, 800));

      final title = tester.getRect(find.text('Sunday'));
      final row = _rowOf(tester, 1);
      expect(row.left > title.right, isBeside);
      expect(row.top > title.bottom, !isBeside);
      expect(find.byType(ButtonRow).evaluate().isNotEmpty, !isBeside);
      if (isBeside) {
        expect(tester.getRect(find.byType(RowList)).width, greaterThanOrEqualTo(700 - 56 - 30));
      }
      await ctx.finish();
    });
  }

  testWidgets('a TV has it beside the list, also with everything as large as it goes', (tester) async {
    final ctx = await _open(tester);
    ctx.services.zoomOf(ctx.session).value = 125;
    await ctx.settle();

    expect(_rowOf(tester, 1).left, greaterThan(tester.getRect(find.text('Sunday')).left + 300));
    expect(_focused(tester), 'Film 1');
    await ctx.finish();
  });

  group('a tablet that is turned under a finger', () {
    const upright = Size(820, 1180);

    Future<void> scroll(TestContext ctx, {int times = 1}) async {
      final Size(:width, :height) = ctx.tester.view.physicalSize;
      final from = Offset(width - 200, height * 0.8);
      for (var i = 0; i < times; i++) {
        await ctx.fingers.pull(from, from - const Offset(0, 300));
      }
      await ctx.settle();
    }

    Future<void> turn(TestContext ctx, Size size) async {
      ctx.tester.view.physicalSize = size;
      await ctx.settle();
    }

    /// The films that are whole on the screen.
    Iterable<int> seen(WidgetTester tester) {
      final screen = Offset.zero & tester.view.physicalSize;
      return [
        for (var film = 1; film <= 40; film++)
          if (find.widgetWithText(PictureRow, 'Film $film').evaluate().isNotEmpty)
            if (_rowOf(tester, film) case final row when screen.expandToInclude(row) == screen) film,
      ];
    }

    testWidgets('goes on from the lines that were in sight, and back to where it was', (tester) async {
      final ctx = await _open(tester, phone: upright);
      await scroll(ctx, times: 5);
      final before = seen(tester);
      expect(before.first, greaterThan(5));

      await turn(ctx, upright.flipped);
      expect(seen(tester), contains(before.first));
      await turn(ctx, upright);

      expect(seen(tester), before);
      await ctx.finish();
    });

    testWidgets('goes on from lines that someone went to beside the picture', (tester) async {
      final ctx = await _open(tester, phone: upright.flipped);
      await scroll(ctx, times: 8);
      final before = seen(tester);
      expect(before.first, greaterThan(12));

      await turn(ctx, upright);
      expect(seen(tester), containsAll(before.take(3)));

      await scroll(ctx, times: 2);
      final further = seen(tester);
      await turn(ctx, upright.flipped);
      await turn(ctx, upright);
      expect(seen(tester), further);
      await ctx.finish();
    });

    testWidgets('stays at its top while nobody has scrolled', (tester) async {
      final ctx = await _open(tester, phone: upright.flipped);

      await turn(ctx, upright);
      final title = tester.getRect(find.text('Sunday'));
      expect(title.top, lessThan(300));
      await turn(ctx, upright.flipped);
      await turn(ctx, upright);

      expect(tester.getRect(find.text('Sunday')), title);
      await ctx.finish();
    });
  });

  group('above the list', () {
    testWidgets('the picture is left of the words, and all of it scrolls away as one', (tester) async {
      final ctx = await _open(tester, phone: _phone);

      final title = tester.getRect(find.text('Sunday'));
      final play = tester.getRect(find.byType(BroadButton));
      expect((play.left, play.right), (16, 374));
      expect(title.left, greaterThan(16 + 136));
      expect(play.top, greaterThan(title.bottom));
      expect(_rowOf(tester, 1).top, greaterThan(play.bottom + 68));
      expect(
        (_rowOf(tester, 1).left, _rowOf(tester, 1).right),
        (4, 386 - fingerRoom),
        reason: 'its picture stands under the others, and the button for its menu under the last one',
      );
      expectTargets(tester);

      final before = _rowOf(tester, 2).top;
      await ctx.fingers.pull(const Offset(200, 700), const Offset(200, 500));
      await tester.pumpAndSettle();
      final moved = before - _rowOf(tester, 2).top;
      expect(moved, greaterThan(150));
      expect(tester.getRect(find.text('Sunday')).top, title.top - moved);
      await ctx.finish();
    });

    testWidgets('of thousands only what is in sight is built, and the last one is above the lower edge', (
      tester,
    ) async {
      final ctx = await _open(tester, phone: _phone, count: 5000);
      expect(find.byType(PictureRow).evaluate().length, lessThan(20));

      await ctx.fingers.pull(const Offset(200, 700), const Offset(200, 500));
      final list = find.ancestor(of: find.byType(PictureRow).first, matching: find.byType(Scrollable)).first;
      final position = tester.state<ScrollableState>(list).position;
      position.jumpTo(position.maxScrollExtent);
      await ctx.settle();

      expect(find.byType(PictureRow).evaluate().length, lessThan(20));
      expect(_rowOf(tester, 5000).bottom, lessThanOrEqualTo(844 - 34));
      await ctx.finish();
    });

    testWidgets('the page begins at its top, with the keys on its actions, and they go on into the list', (
      tester,
    ) async {
      final ctx = await _open(tester, window: const Size(480, 700));
      final top = tester.getRect(find.text('Sunday')).top;
      String lit() => tester.widget<BroadButton>(find.byType(BroadButton)).isFocused ? 'Play' : '${_focused(tester)}';
      expect(lit(), 'Play');

      await ctx.press([down, down]);
      expect(_focused(tester), 'Film 1');
      expect(tester.widget<ButtonTile>(find.byType(ButtonTile).first).isFocused, isFalse);

      await ctx.press([for (var i = 0; i < 9; i++) down]);
      expect(_focused(tester), 'Film 10');
      expect(_rowOf(tester, 10).center.dy, closeTo(350, 60));

      await ctx.press([for (var i = 0; i < 10; i++) up]);
      expect(_focused(tester), isNull);
      expect(tester.getRect(find.text('Sunday')).top, top);
      await ctx.press([up]);
      expect(lit(), 'Play');
      await ctx.finish();
    });

    testWidgets('after a finger, the first key shows a highlight in sight', (tester) async {
      final ctx = await _open(tester, phone: _phone);
      bool isOnActions() => primaryFocus!.context!.findAncestorWidgetOfExactType<ButtonRow>() != null;
      await ctx.fingers.pull(const Offset(200, 700), const Offset(200, 640));
      await ctx.settle();
      expect(isOnActions(), isTrue, reason: 'they are still there');

      await ctx.fingers.pull(const Offset(200, 700), const Offset(200, 100));
      await ctx.settle();
      await sendKey(tester, down);
      await ctx.settle();

      final film = int.parse(_focused(tester)!.split(' ').last);
      final row = _rowOf(tester, film);
      expect(row.center.dy > 47 && row.bottom <= 844 - 34, isTrue, reason: '$row');
      await sendKey(tester, down);
      await ctx.settle();
      expect(_focused(tester), 'Film ${film + 1}');
      await ctx.finish();
    });

    testWidgets('a tap plays what it is on, and holding opens its menu', (tester) async {
      final ctx = await _open(tester, phone: _phone);
      final row = _rowOf(tester, 2);

      await ctx.fingers.hold(row.center);
      await ctx.settle();
      expect(ctx.choices, isNotEmpty);
      await ctx.back();

      await ctx.fingers.tap(row.center);
      await ctx.settle();
      expect(ctx.session.player.state.value.item?.id, 'm2');
      await ctx.finish();
    });

    testWidgets('a phone that is turned stays at what was in sight', (tester) async {
      final ctx = await _open(tester, phone: _phone);
      await ctx.press([down, down, for (var i = 0; i < 11; i++) down]);
      expect(_focused(tester), 'Film 12');

      for (final size in const [Size(844, 390), Size(1180, 820), Size(390, 844)]) {
        tester.view.physicalSize = size;
        await ctx.settle();

        expect(_focused(tester), 'Film 12');
        final row = _rowOf(tester, 12);
        expect(row.top >= 0 && row.bottom <= size.height, isTrue, reason: '$row on $size');
      }
      await ctx.finish();
    });

    testWidgets('it is there before the list is, and when there is none', (tester) async {
      final ctx = await _open(tester, phone: _phone, count: 0);

      expect(find.text('Sunday'), findsOneWidget);
      expect(find.text('Nothing in it yet'), findsOneWidget);
      expect(find.byType(Spinner), findsNothing);
      await ctx.finish();
    });

    testWidgets('nothing is cut with large texts', (tester) async {
      final ctx = await _open(tester, phone: _phone, textScale: 2);

      final title = tester.renderObject<RenderParagraph>(find.text('Sunday'));
      expect((title.didExceedMaxLines, title.size.width <= 390), (false, true));
      expectTargets(tester);
      expect(tester.takeException(), isNull);
      await ctx.finish();
    });
  });
}

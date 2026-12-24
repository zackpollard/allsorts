import 'dart:async';

import 'package:client/components/item_card.dart';
import 'package:client/components/item_grid.dart';
import 'package:client/components/picture_card.dart';
import 'package:client/components/room.dart';
import 'package:client/constants.dart';
import 'package:client/input/remote.dart';
import 'package:client/theme.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

void main() {
  const total = 200;
  const perPage = 21;

  Future<void> show(
    WidgetTester tester,
    PagedList<BaseItemDto> items, {
    CardShape shape = CardShape.poster,
    Size screen = const Size(1280, 720),
    Widget Function(Widget grid)? around,
  }) async {
    tester.view
      ..physicalSize = screen
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final grid = ItemGrid(items: items, isAutofocused: true, shape: shape, onSelect: (_) {});
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery.fromView(view: tester.view, child: around?.call(grid) ?? grid),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, List<LogicalKeyboardKey> keys) async {
    for (final key in keys) {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  /// Films by number, a few rows to a page. What comes after the first page is up to [later].
  PagedList<BaseItemDto> newList({Future<void> Function()? later, int pageSize = perPage}) => PagedList(
    pageSize: pageSize,
    load: (start, limit) async {
      if (start > 0) {
        await later?.call();
      }
      return (items: [for (var i = start; i < start + limit && i < total; i++) BaseItemDto(newFilm(i))], total: total);
    },
  );

  Finder highlighted() => find.byWidgetPredicate(
    (widget) => (widget is ItemCard && widget.isFocused) || (widget is EmptyCard && widget.isFocused),
  );

  const toSecondPage = [down, down, down, down];

  testWidgets('a step builds the two cards it is between, and those that come into view', (tester) async {
    final items = newList();
    await show(tester, items);

    expect(await countBuilt<PictureCard>(() => press(tester, [right])), 2);
    const columns = 7;
    expect(await countBuilt<PictureCard>(() => press(tester, [down])), lessThanOrEqualTo(2 + columns));
  });

  testWidgets('shows where the remote is among titles that are still loading', (tester) async {
    await show(tester, newList(later: () => Completer<void>().future));

    await press(tester, toSecondPage);

    expect(tester.widget(highlighted()), isA<EmptyCard>());
  });

  testWidgets('has every title before a held key gets to it, also when the server takes its time', (tester) async {
    await show(tester, newList(pageSize: 60, later: () => Future.delayed(const Duration(milliseconds: 400))));

    await tester.sendKeyDownEvent(down);
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(EmptyCard, skipOffstage: false), findsNothing);
      await tester.sendKeyRepeatEvent(down);
    }
    await tester.sendKeyUpEvent(down);
    await tester.pumpAndSettle();

    expect(tester.widget<ItemCard>(highlighted()).item.name, 'Film 182');
  });

  testWidgets('asks again for titles that failed when one of them is pressed', (tester) async {
    var isBroken = true;
    await show(tester, newList(later: () async => isBroken ? throw const RequestRejected(500, '') : null));
    await press(tester, toSecondPage);
    expect(tester.widget(highlighted()), isA<EmptyCard>());

    isBroken = false;
    await press(tester, [select]);

    expect(tester.widget<ItemCard>(highlighted()).item.name, 'Film 28');
  });

  testWidgets('keeps the highlighted title on the screen when the cards change their shape', (tester) async {
    final items = newList();
    await show(tester, items);
    await press(tester, [for (var i = 0; i < 21; i++) down, right, right]);
    expect(tester.widget<ItemCard>(highlighted()).item.name, 'Film 149');

    for (final shape in [CardShape.wide, CardShape.poster]) {
      await show(tester, items, shape: shape);

      expect(tester.widget<ItemCard>(highlighted()).item.name, 'Film 149');
      expect(tester.getRect(highlighted()).top, inInclusiveRange(0, 720 - shape.sizeIn(const Room()).height));
    }
  });

  testWidgets('keeps the highlighted title on the screen when there is room for fewer cards', (tester) async {
    final items = newList();
    await show(tester, items);
    await press(tester, [for (var i = 0; i < 21; i++) down, right, right]);

    await show(tester, items, screen: const Size(1000, 562));

    expect(tester.widget<ItemCard>(highlighted()).item.name, 'Film 149');
    expect(tester.getRect(highlighted()).top, inInclusiveRange(0, 562 - Sizes.poster.height));
    await press(tester, [down]);
    expect(tester.widget<ItemCard>(highlighted()).item.name, 'Film 154');
  });

  testWidgets('leaves its last row with a new press, not with a held key', (tester) async {
    final unused = <RemoteKey>[];
    await show(
      tester,
      PagedList.of([for (var i = 0; i < 9; i++) BaseItemDto(newFilm(i))]),
      around: (grid) => RemoteArea(
        canFocus: false,
        onPress: (press) {
          unused.add(press.key);
          return true;
        },
        child: Align(
          alignment: Alignment.topLeft,
          child: Builder(
            builder: (context) => SizedBox(
              height: ItemGrid.heightFor(context, count: 9, shape: CardShape.poster),
              child: grid,
            ),
          ),
        ),
      ),
    );

    await tester.sendKeyDownEvent(down);
    await tester.sendKeyRepeatEvent(down);
    await tester.sendKeyUpEvent(down);
    await tester.pumpAndSettle();

    expect(tester.widget<ItemCard>(highlighted()).item.name, 'Film 7');
    expect(unused, isEmpty);
    // All of it was in sight.
    expect(tester.state<ScrollableState>(find.byType(Scrollable)).position.maxScrollExtent, 0);
    await press(tester, [down]);
    expect(unused, [RemoteKey.down]);
  });

  testWidgets('starts at the top of another list', (tester) async {
    await show(tester, newList());
    await press(tester, [for (var i = 0; i < 8; i++) down]);
    expect(tester.widget<ItemCard>(highlighted()).item.name, 'Film 56');

    await show(tester, newList());

    expect(tester.widget<ItemCard>(highlighted()).item.name, 'Film 0');
    expect(tester.getRect(highlighted()).top, inInclusiveRange(0, 40));
    await tester.pump(spinnerDelay);
  });

  testWidgets('keeps its place in a new version of its list', (tester) async {
    await show(tester, newList());
    await press(tester, [for (var i = 0; i < 8; i++) down]);
    final top = tester.getRect(highlighted()).top;

    final newer = newList();
    await newer.ensure(0);
    await show(tester, newer);

    expect(tester.widget<ItemCard>(highlighted()).item.name, 'Film 56');
    expect(tester.getRect(highlighted()).top, top);
  });
}

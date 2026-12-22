import 'dart:async';

import 'package:client/components/item_card.dart';
import 'package:client/components/item_grid.dart';
import 'package:client/constants.dart';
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
  }) async {
    tester.view
      ..physicalSize = screen
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery.fromView(
          view: tester.view,
          child: ItemGrid(items: items, isAutofocused: true, shape: shape, onSelect: (_) {}),
        ),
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
  PagedList<BaseItemDto> newList({Future<void> Function()? later}) => PagedList(
    pageSize: perPage,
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

  testWidgets('shows where the remote is among titles that are still loading', (tester) async {
    await show(tester, newList(later: () => Completer<void>().future));

    await press(tester, toSecondPage);

    expect(tester.widget(highlighted()), isA<EmptyCard>());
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
      expect(tester.getRect(highlighted()).top, inInclusiveRange(0, 720 - shape.size.height));
    }
  });

  testWidgets('keeps the highlighted title on the screen when there is room for fewer cards', (tester) async {
    final items = newList();
    await show(tester, items);
    await press(tester, [for (var i = 0; i < 21; i++) down, right, right]);

    await show(tester, items, screen: const Size(1000, 562));

    expect(tester.widget<ItemCard>(highlighted()).item.name, 'Film 149');
    expect(tester.getRect(highlighted()).top, inInclusiveRange(0, 562 - CardShape.poster.size.height));
    await press(tester, [down]);
    expect(tester.widget<ItemCard>(highlighted()).item.name, 'Film 154');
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

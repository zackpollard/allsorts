import 'package:client/components/button_row.dart';
import 'package:client/components/button_tiles.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/components/pressable.dart';
import 'package:client/components/room.dart';
import 'package:client/components/room_text.dart';
import 'package:client/components/section_column.dart';
import 'package:client/icons.dart';
import 'package:client/input/hands.dart';
import 'package:client/scope.dart';
import 'package:client/theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fingers.dart';
import 'harness.dart';

RowAction newAction(String label) => RowAction(label: label, onSelect: () {});

/// The button the remote is on.
String? highlighted(WidgetTester tester) {
  final row = tester.widget<ButtonRow>(find.byType(ButtonRow));
  for (final action in row.actions) {
    final box = tester.widget<Container>(find.ancestor(of: find.text(action.label), matching: find.byType(Container)));
    if ((box.decoration! as BoxDecoration).color == const Color(0xFFFFFFFF)) {
      return action.label;
    }
  }
  return null;
}

void main() {
  Future<void> show(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(data: const MediaQueryData(), child: child),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  testWidgets('keeps the highlighted button in view when the screen gets narrower', (tester) async {
    addTearDown(tester.view.reset);
    final row = Align(
      alignment: Alignment.topLeft,
      child: ButtonRow(isAutofocused: true, actions: [for (var i = 0; i < 12; i++) newAction('button $i')]),
    );
    Future<void> showOn(double width) async {
      tester.view
        ..physicalSize = Size(width, 600)
        ..devicePixelRatio = 1;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery.fromView(view: tester.view, child: row),
        ),
      );
      await tester.pumpAndSettle();
    }

    await showOn(4000);
    for (var i = 0; i < 8; i++) {
      await press(tester, right);
    }
    await showOn(600);

    expect(highlighted(tester), 'button 8');
    expect(tester.getCenter(find.text('button 8')).dx, inInclusiveRange(0, 600));
  });

  testWidgets('moving along a row leaves the page where it is', (tester) async {
    await show(
      tester,
      SectionColumn(
        sections: [
          Section(
            height: 500,
            builder: (node, {required isAutofocused}) => Align(
              alignment: Alignment.bottomLeft,
              child: ButtonRow(
                focusNode: node,
                isAutofocused: isAutofocused,
                actions: [newAction('one'), newAction('two')],
              ),
            ),
          ),
          Section(height: 900, builder: (node, {required isAutofocused}) => const SizedBox()),
        ],
      ),
    );
    final top = tester.getTopLeft(find.text('one')).dy;

    await press(tester, right);

    expect(tester.getTopLeft(find.text('one')).dy, top);
  });

  testWidgets('the highlight stays on its button when others come and go', (tester) async {
    Widget newRow(List<String> labels) =>
        ButtonRow(isAutofocused: true, actions: [for (final label in labels) newAction(label)]);
    await show(tester, newRow(['Resume', 'From the start', 'Watched', 'Favourite']));
    await press(tester, right);
    await press(tester, right);
    expect(highlighted(tester), 'Watched');

    await show(tester, newRow(['Play', 'Watched', 'Favourite']));
    expect(highlighted(tester), 'Watched');

    await show(tester, newRow(['Play']));
    expect(highlighted(tester), 'Play');
  });

  testWidgets('a button brings the highlight to itself once for each reason', (tester) async {
    Widget newRow(Object? reason) => ButtonRow(
      isAutofocused: true,
      actions: [
        newAction('Play'),
        RowAction(label: 'Next', summons: reason, onSelect: () {}),
      ],
    );
    await show(tester, newRow(null));
    expect(highlighted(tester), 'Play');

    await show(tester, newRow('first end'));
    expect(highlighted(tester), 'Next');

    await press(tester, left);
    await show(tester, newRow('first end'));
    expect(highlighted(tester), 'Play');

    await show(tester, newRow('second end'));
    expect(highlighted(tester), 'Next');
  });

  testWidgets('a row nobody has been to yet begins with its first button', (tester) async {
    final other = FocusNode();
    addTearDown(other.dispose);
    Widget newRow(List<String> labels) => Column(
      children: [
        Focus(focusNode: other, autofocus: true, child: const SizedBox()),
        ButtonRow(actions: [for (final label in labels) newAction(label)]),
      ],
    );
    await show(tester, newRow(['More']));

    await show(tester, newRow(['Audio', 'More']));
    other.nextFocus();
    await tester.pumpAndSettle();

    expect(highlighted(tester), 'Audio');
  });

  testWidgets('a quiet row keeps its place when a button comes in front while a menu is open', (tester) async {
    final row = FocusNode();
    final menu = FocusNode();
    addTearDown(row.dispose);
    addTearDown(menu.dispose);
    Widget newRow(List<String> labels) => Column(
      children: [
        ButtonRow(
          focusNode: row,
          isAutofocused: true,
          isQuiet: true,
          actions: [for (final label in labels) newAction(label)],
        ),
        Focus(focusNode: menu, child: const SizedBox()),
      ],
    );
    await show(tester, newRow(['Audio', 'More']));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    menu.requestFocus();
    await tester.pumpAndSettle();

    await show(tester, newRow(['Go to live', 'Audio', 'More']));
    row.requestFocus();
    await tester.pumpAndSettle();

    expect(highlighted(tester), 'More');
  });

  testWidgets('a quiet row begins at what is open, also when that is far away', (tester) async {
    final row = FocusNode();
    addTearDown(row.dispose);
    await show(
      tester,
      Column(
        children: [
          ButtonRow(
            focusNode: row,
            isQuiet: true,
            actions: [for (var i = 1; i <= 30; i++) RowAction(label: 'Season $i', isOn: i == 28, onSelect: () {})],
          ),
        ],
      ),
    );

    row.requestFocus();
    await tester.pumpAndSettle();

    expect(highlighted(tester), 'Season 28');
    expect(tester.getRect(find.text('Season 28')).right, lessThanOrEqualTo(800));
  });

  testWidgets('a highlight that has already moved on is not taken back to what has just opened', (tester) async {
    Widget newRow(int open) => ButtonRow(
      isAutofocused: true,
      isQuiet: true,
      actions: [for (var i = 0; i < 4; i++) RowAction(label: '$i', isOn: i == open, onSelect: () {})],
    );
    await show(tester, newRow(0));
    await press(tester, LogicalKeyboardKey.arrowRight);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await show(tester, newRow(1));

    expect(highlighted(tester), '2');
  });

  group('on a narrow page', () {
    final done = <String>[];
    setUp(done.clear);

    /// As wide as what a phone of 390 has between its margins.
    Future<void> showNarrow(
      WidgetTester tester,
      List<RowAction> actions, {
      RowKind kind = RowKind.actions,
      bool isQuiet = false,
      double growth = 1,
      FocusNode? focusNode,
    }) async {
      tester.view
        ..physicalSize = const Size(390, 844)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.runAsync(TestContext.loadRealText);
      const room = Room(step: RoomStep.narrow);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: MediaQueryData(
              size: tester.view.physicalSize,
              textScaler: RoomText.scaler(room, growth: growth),
            ),
            child: TypefaceScope(
              child: RoomScope(
                room: room,
                child: Navigator(
                  key: UniqueKey(),
                  onGenerateRoute: (_) => PageRouteBuilder<void>(
                    pageBuilder: (_, _, _) => Align(
                      alignment: Alignment.topLeft,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: ButtonRow(
                          kind: kind,
                          isQuiet: isQuiet,
                          focusNode: focusNode,
                          isAutofocused: focusNode == null,
                          actions: actions,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    RowAction newWork(String label, {bool isMain = false}) =>
        RowAction(label: label, icon: AppIcons.play, isMain: isMain, onSelect: () => done.add(label));

    List<RowAction> newFilm(int others) => [
      newWork('Play', isMain: true),
      for (final label in [
        'Download',
        'Mark as watched',
        'Favourite',
        'From the start',
        'Trailer',
        'Play on another device',
        'Shuffle',
        'About', //
      ].take(others))
        newWork(label),
    ];

    Rect placeOf(WidgetTester tester, String label) => tester.getRect(
      find.ancestor(of: find.text(label), matching: find.byWidgetPredicate((w) => w is ButtonTile || w is BroadButton)),
    );

    testWidgets('the main action takes the whole line, and up to four others are equal tiles below it', (tester) async {
      await showNarrow(tester, newFilm(4));

      expect(placeOf(tester, 'Play'), const Rect.fromLTRB(16, 16, 374, 68));
      final tiles = [
        for (final label in ['Download', 'Mark as watched', 'Favourite', 'From the start']) placeOf(tester, label),
      ];
      expect({for (final tile in tiles) (tile.top, tile.size)}, hasLength(1));
      expect((tiles.first.left, tiles.last.right), (16, 374));
      expect(tiles[1].left - tiles[0].right, 8);
      expect(find.text('More'), findsNothing);
      expectTargets(tester);
    });

    testWidgets('above other things all stay in one line, the main one over what the icons leave', (tester) async {
      Rect iconOf(IconData icon) =>
          tester.getRect(find.ancestor(of: find.byIcon(icon), matching: find.byType(BroadButton)));
      for (final growth in [1.0, 2.0]) {
        await showNarrow(
          tester,
          [
            newWork('Resume', isMain: true),
            RowAction(
              label: 'From the start',
              icon: AppIcons.replay,
              isIconOnly: true,
              onSelect: () => done.add('start'),
            ),
            RowAction(label: 'More', icon: AppIcons.more, isIconOnly: true, onSelect: () => done.add('more')),
          ],
          kind: RowKind.start,
          growth: growth,
        );

        final (main, start, more) = (placeOf(tester, 'Resume'), iconOf(AppIcons.replay), iconOf(AppIcons.more));
        expect((main.left, start.left - main.right, more.left - start.right, more.right), (16, 10, 10, 374));
        expect((start.width, more.width), (52, 52));
        expect({main.height, start.height, more.height}, hasLength(1));
        expect(find.text('More'), findsNothing);
        expect(find.bySemanticsLabel('From the start'), findsOneWidget);
        expectTargets(tester);
      }

      for (final key in [right, right, right, select]) {
        await press(tester, key);
      }

      expect(done, ['more']);
    });

    testWidgets('of more than four, the last tile opens the rest', (tester) async {
      await showNarrow(tester, newFilm(8));

      expect(find.byType(ButtonTile), findsNWidgets(4));
      expect(find.text('From the start'), findsNothing);
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(
        [for (final row in tester.widgetList<OptionRow>(find.byType(OptionRow))) row.option.label],
        ['From the start', 'Trailer', 'Play on another device', 'Shuffle', 'About'],
      );

      await tester.tap(find.text('Shuffle'));
      await tester.pumpAndSettle();
      expect(done, ['Shuffle']);
      expect(find.byType(OptionRow), findsNothing);
    });

    testWidgets('without a main action there are only tiles, and without others only that', (tester) async {
      await showNarrow(tester, newFilm(3).sublist(1));
      expect((find.byType(ButtonTile).evaluate().length, find.byType(BroadButton).evaluate().length), (3, 0));

      await showNarrow(tester, newFilm(0));
      expect((find.byType(ButtonTile).evaluate().length, find.byType(BroadButton).evaluate().length), (0, 1));

      await showNarrow(tester, const []);
      expect(find.byType(Pressable), findsNothing);
    });

    testWidgets('what can be done with a video is all in sight, in no more lines than its names need', (tester) async {
      final actions = [
        for (final label in ['Channels', 'Number', 'Record', 'Guide', 'More']) newWork(label),
      ];
      List<double> linesOf() => {for (final action in actions) placeOf(tester, action.label).top}.toList();
      await showNarrow(tester, actions, kind: RowKind.tiles);
      expect(linesOf(), hasLength(1));
      expect(find.byType(ButtonTile), findsNWidgets(5));

      await showNarrow(tester, actions, kind: RowKind.tiles, growth: 1.5);
      expect(linesOf(), hasLength(2));
      expect(find.byType(ButtonTile), findsNWidgets(5));
      expectTargets(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(select);
      expect(done, ['Guide'], reason: 'it is below the first one');

      await showNarrow(tester, actions, kind: RowKind.tiles, growth: 3);
      expect(linesOf(), hasLength(5));
      expect(find.byType(BroadButton), findsNWidgets(5));
    });

    testWidgets('large texts make full buttons of the tiles, below each other', (tester) async {
      await showNarrow(tester, newFilm(8), growth: 1.6);

      expect(find.byType(ButtonTile), findsNothing);
      final places = [
        for (final label in ['Play', 'Download', 'Mark as watched', 'Favourite', 'More']) placeOf(tester, label),
      ];
      for (final (index, place) in places.indexed) {
        expect((place.left, place.right), (16, 374));
        expect(place.height, greaterThanOrEqualTo(52));
        expect(place.top, index == 0 ? 16 : places[index - 1].bottom + 10);
      }
      await tester.tap(find.text('Favourite'));
      expect(done, ['Favourite']);
    });

    testWidgets('a tile says it shorter, and the menu in full', (tester) async {
      RowAction newLong(String label, String word) => RowAction(label: label, word: word, onSelect: () {});
      await showNarrow(tester, [
        newLong('Play from the start', 'From the start'),
        newWork('b'),
        newWork('c'),
        newWork('d'),
        newLong('Play the trailer', 'Trailer'),
      ]);
      expect(find.text('From the start'), findsOneWidget);
      expect(find.text('Play from the start'), findsNothing);

      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(find.text('Play the trailer'), findsOneWidget);
    });

    testWidgets('the main action says more in a quieter tone, and in a line of its own where it does not fit', (
      tester,
    ) async {
      for (final (growth, isBeside) in [(1.0, true), (2.0, false)]) {
        await showNarrow(tester, [
          RowAction(
            label: 'Resume S2 E3 from 14:20',
            word: 'Resume S2 E3',
            detail: '24 min left',
            isMain: true,
            onSelect: () {},
          ),
        ], growth: growth);

        final name = find.textContaining('Resume S2 E3', findRichText: true);
        final text = tester.renderObject<RenderParagraph>(name);
        List<Rect> boxesOf(String part) {
          final start = text.text.toPlainText().replaceAll('\u00a0', ' ').indexOf(part);
          expect(start, greaterThanOrEqualTo(0));
          final boxes = text.getBoxesForSelection(TextSelection(baseOffset: start, extentOffset: start + part.length));
          return [for (final box in boxes) box.toRect()];
        }

        final (words, more) = (boxesOf('Resume S2 E3'), boxesOf('24 min left'));
        expect((words.length, more.length), (1, 1));
        expect(more.single.top < words.single.bottom, isBeside);
        expect(tester.getSemantics(find.byType(BroadButton)).label, 'Resume S2 E3, 24 min left');
      }
    });

    testWidgets('a word that does not fit on a tile is never taken apart', (tester) async {
      await showNarrow(tester, [newWork('Rekommendationen'), newWork('b'), newWork('c'), newWork('d')]);

      expect(find.byType(ButtonTile), findsNothing);
      expect(find.byType(BroadButton), findsNWidgets(4));
    });

    testWidgets('the same goes for few tiles with large texts', (tester) async {
      await showNarrow(tester, [newWork('Watched'), newWork('Favourite'), newWork('More')], growth: 2);

      expect(find.byType(ButtonTile), findsNothing);
    });

    testWidgets('keys go from line to line and through each of them, and leave at the ends', (tester) async {
      final unused = <LogicalKeyboardKey>[];
      await showNarrow(tester, newFilm(8));
      Focus.of(tester.element(find.byType(ButtonTile).first)).parent!.onKeyEvent = (_, event) {
        if (event is KeyDownEvent) {
          unused.add(event.logicalKey);
        }
        return KeyEventResult.handled;
      };
      String lit() => [
        for (final widget in tester.widgetList(find.byWidgetPredicate((w) => w is ButtonTile || w is BroadButton)))
          if (widget case ButtonTile(isFocused: true, :final label) || BroadButton(isFocused: true, :final label))
            label,
      ].join(', ');

      expect(lit(), 'Play');
      for (final (key, expected) in [
        (down, 'Download'),
        (right, 'Mark as watched'),
        (right, 'Favourite'),
        (right, 'More'),
        (right, 'More'),
        (up, 'Play'),
        (down, 'Download'),
        (left, 'Download'),
      ]) {
        await press(tester, key);
        expect(lit(), expected);
      }
      expect(unused, isEmpty);

      await press(tester, down);
      await press(tester, up);
      await press(tester, up);
      expect(unused, [down, up]);

      await press(tester, down);
      for (var i = 0; i < 3; i++) {
        await press(tester, right);
      }
      await press(tester, select);
      expect(find.byType(OptionRow), findsNWidgets(5));
    });

    testWidgets('only one button is white: the main one, or the one the keys are on', (tester) async {
      final node = FocusNode();
      addTearDown(node.dispose);
      List<bool> white() => [
        for (final widget in tester.widgetList(find.byWidgetPredicate((w) => w is ButtonTile || w is BroadButton)))
          switch (widget) {
            ButtonTile(:final isFocused) || BroadButton(:final isFocused) => isFocused,
            _ => false,
          },
      ];
      await showNarrow(tester, newFilm(2), focusNode: node);
      expect(white(), [true, false, false]);

      node.requestFocus();
      await tester.pumpAndSettle();
      await press(tester, down);
      expect(white(), [false, true, false]);
    });

    testWidgets('answers are beside each other as long as they fit, and all of them are there', (tester) async {
      await showNarrow(tester, [newWork('Sign out'), newWork('Cancel')], kind: RowKind.choices);
      expect(placeOf(tester, 'Sign out').size, placeOf(tester, 'Cancel').size);
      expect(placeOf(tester, 'Sign out').top, placeOf(tester, 'Cancel').top);
      expect(tester.widget<BroadButton>(find.byType(BroadButton).first).isFocused, isTrue);

      const long = ['Try again', 'Open the settings', 'Enter another address', 'Look for others', 'Cancel'];
      await showNarrow(tester, [for (final label in long) newWork(label)], kind: RowKind.choices);
      final tops = [for (final label in long) placeOf(tester, label).top];
      expect(tops, [for (var i = 0; i < 5; i++) 16 + 62 * i]);
      expect(find.text('More'), findsNothing);
    });

    testWidgets('names without a ground begin where everything else on the page does', (tester) async {
      await showNarrow(tester, [newAction('Guide'), newAction('Channels')], kind: RowKind.tools, isQuiet: true);

      final row = tester.getRect(find.byType(ButtonRow));
      expect(tester.getRect(find.text('Guide')).left - row.left, const Room(step: RoomStep.narrow).margin);
      expect(row.width, tester.getRect(find.text('Channels')).right + 16 - row.left);
    });

    testWidgets('tools stay in one line that scrolls', (tester) async {
      await showNarrow(tester, newFilm(8), kind: RowKind.tools);

      expect(find.byType(ButtonTile), findsNothing);
      expect(find.text('More'), findsNothing);
      expect(tester.getCenter(find.text('About')).dy, tester.getCenter(find.text('Play')).dy);
      expect(tester.getRect(find.text('About')).left, greaterThan(390));
    });
  });

  group('in one line an arm away', () {
    Future<TestContext> show(
      WidgetTester tester,
      List<RowAction> actions, {
      Size? phone,
      Size? window,
      double? inset,
    }) async {
      final ctx = TestContext(tester, const {});
      await ctx.begin(isSignedIn: false, phone: phone, window: window);
      final size = phone ?? window!;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery.fromView(
            view: tester.view,
            child: ServicesScope(
              services: ctx.services,
              child: RoomScope(
                room: Room.on(size),
                child: HandsHost(
                  hands: ctx.services.hands,
                  child: TypefaceScope(
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: ButtonRow(kind: RowKind.actions, actions: actions, inset: inset),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return ctx;
    }

    List<RowAction> newActions() => [
      RowAction(
        label: 'Resume from 1:12:00',
        word: 'Resume',
        detail: '42 min left',
        icon: AppIcons.play,
        isMain: true,
        onSelect: () {},
      ),
      RowAction(label: 'Play from the start', word: 'From the start', icon: AppIcons.replay, onSelect: () {}),
      RowAction(label: 'Watched', icon: AppIcons.check, onSelect: () {}),
      RowAction(label: 'Favourite', icon: AppIcons.favorite, onSelect: () {}),
    ];

    /// What the buttons say, up to their icons.
    List<String> names(WidgetTester tester) => [
      for (final text in tester.widgetList<Text>(find.byType(Text)))
        (text.data ?? text.textSpan!.toPlainText()).replaceAll('\u00a0', ' '),
    ];

    testWidgets('names get shorter before the last ones go', (tester) async {
      await show(tester, newActions(), phone: const Size(900, 1180));
      expect(names(tester), ['Resume  42 min left', 'Play from the start', 'Watched', 'Favourite']);

      await show(tester, newActions(), phone: const Size(760, 1180));
      expect(names(tester), ['Resume  42 min left', 'From the start', 'Watched', 'Favourite']);

      await show(tester, newActions(), phone: const Size(700, 1180));
      expect(names(tester), ['Resume  42 min left', 'From the start', 'Watched']);
    });

    testWidgets('closer together more of them keep their names', (tester) async {
      await show(tester, newActions(), phone: const Size(700, 1180), inset: 12);

      expect(names(tester), ['Resume  42 min left', 'From the start', 'Watched', 'Favourite']);
    });

    testWidgets('names stay where the icons are the same, but not for a mouse', (tester) async {
      List<RowAction> newGenres() => [
        for (final genre in ['Drama', 'Science Fiction', 'Thriller', 'Adventure'])
          RowAction(label: genre, icon: AppIcons.play, onSelect: () {}),
      ];
      final ctx = await show(tester, newGenres(), phone: const Size(500, 1180));
      expect(names(tester), ['Drama', 'Science Fiction', 'Thriller', 'Adventure']);

      await show(tester, newGenres(), phone: const Size(620, 1180));
      expect(names(tester), ['Drama', 'Science Fiction', 'Thriller', 'Adventure']);

      ctx.services.hands!.useMouse();
      await show(tester, newGenres(), window: const Size(620, 1180));
      expect(names(tester), ['Drama', 'Science Fiction', 'Thriller']);
    });

    testWidgets('as on a TV where there is as much room', (tester) async {
      await show(tester, newActions(), phone: const Size(1180, 820));

      expect(names(tester), ['Resume from 1:12:00', 'Play from the start', 'Watched', 'Favourite']);
    });

    testWidgets('the main action is white for fingers alone', (tester) async {
      List<bool> white() => [
        for (final text in tester.widgetList<Text>(find.byType(Text))) text.style!.color == Palette.onFocus,
      ];
      final ctx = await show(tester, newActions(), phone: const Size(1180, 820));
      expect(white(), [true, false, false, false]);

      ctx.services.hands!.useMouse();
      await tester.pumpAndSettle();
      expect(white(), [false, false, false, false]);
    });
  });

  group('that is longer than a phone is wide', () {
    late TestContext ctx;
    late ValueNotifier<List<RowAction>> actions;

    /// Eight buttons. Of pages the one that is tapped opens, and tools say something else then.
    List<RowAction> newActions({int? open, bool isTold = false}) => [
      for (var i = 0; i < 8; i++)
        RowAction(
          id: '$i',
          label: isTold ? 'Button $i.' : 'Button $i',
          isOn: i == open,
          onSelect: () => actions.value = newActions(open: open == null ? null : i, isTold: true),
        ),
    ];

    Future<void> show(WidgetTester tester, {int? open}) async {
      ctx = TestContext(tester, const {});
      await ctx.begin(isSignedIn: false, phone: const Size(390, 844));
      actions = ValueNotifier(newActions(open: open));
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery.fromView(
            view: tester.view,
            child: ServicesScope(
              services: ctx.services,
              child: HandsHost(
                hands: ctx.services.hands,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: ValueListenableBuilder(
                    valueListenable: actions,
                    builder: (_, actions, _) => ButtonRow(isQuiet: open != null, actions: actions),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    double offset(WidgetTester tester) => tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels;

    Rect placeOf(WidgetTester tester, int button) => tester.getRect(find.textContaining('Button $button'));

    /// Until the third button is in sight, but not in the middle.
    Future<void> pullAlong(WidgetTester tester) async {
      await ctx.fingers.pull(const Offset(350, 20), const Offset(30, 20));
      await tester.pumpAndSettle();
      expect(placeOf(tester, 2).center.dx, inInclusiveRange(100, 190));
    }

    for (final (name, open) in [('tools', null), ('pages', 0)]) {
      testWidgets('$name stay under the finger that taps them', (tester) async {
        await show(tester, open: open);
        await pullAlong(tester);
        final before = offset(tester);

        await ctx.fingers.tap(placeOf(tester, 2).center);
        await tester.pump();
        await tester.pump();
        expect(find.text('Button 2.'), findsOneWidget);
        expect(offset(tester), before);
        await tester.pumpAndSettle();

        expect(offset(tester), before);
        await ctx.finish();
      });
    }

    testWidgets('stays where it is when a button comes in front', (tester) async {
      await show(tester);
      await pullAlong(tester);
      final before = offset(tester);

      actions.value = [newAction('Resume'), ...actions.value];
      await tester.pumpAndSettle();

      expect(offset(tester), before);
      await ctx.finish();
    });

    testWidgets('has what was tapped highlighted and in sight with the next key', (tester) async {
      await show(tester);
      await pullAlong(tester);
      await ctx.fingers.tap(placeOf(tester, 2).center);
      await tester.pumpAndSettle();
      await ctx.fingers.pull(const Offset(40, 20), const Offset(380, 20));
      await tester.pumpAndSettle();
      expect(placeOf(tester, 2).right, greaterThan(390));

      await press(tester, right);

      expect(highlighted(tester), 'Button 2.');
      expect(placeOf(tester, 2).right, lessThan(390));
      await ctx.finish();
    });

    testWidgets('brings a page that was only half in sight out of the edge once it is open', (tester) async {
      await show(tester, open: 0);
      await pullAlong(tester);
      expect(placeOf(tester, 3).right, greaterThan(390));

      await ctx.fingers.tap(Offset(380, placeOf(tester, 3).center.dy));
      await tester.pumpAndSettle();

      expect(find.text('Button 3.'), findsOneWidget);
      expect(placeOf(tester, 3).right, lessThan(390));
      await ctx.finish();
    });

    testWidgets('has the page that is open highlighted with the next key, and not one that opened elsewhere', (
      tester,
    ) async {
      await show(tester, open: 0);
      final opened = <String>[];
      actions.value = [
        for (final (index, action) in actions.value.indexed)
          RowAction(label: action.label, isOn: index == 1, onSelect: () => opened.add(action.label)),
      ];
      await tester.pumpAndSettle();
      await pullAlong(tester);
      // Twice, because the first one brings the focus along.
      for (var i = 1; i <= 2; i++) {
        await ctx.fingers.tap(placeOf(tester, 2).center);
        await tester.pumpAndSettle();
      }
      expect(opened, ['Button 2', 'Button 2']);

      await press(tester, right);

      expect(highlighted(tester), 'Button 1');
      await ctx.finish();
    });

    testWidgets('begins at the page that is open, and goes along when another one opens by itself', (tester) async {
      await show(tester, open: 5);
      expect(placeOf(tester, 5).right, lessThan(390));

      actions.value = newActions(open: 1);
      await tester.pumpAndSettle();

      expect(placeOf(tester, 1).left, greaterThan(0));
      await ctx.finish();
    });
  });

  testWidgets('with more room every row is one line, and only below a video they are tiles', (tester) async {
    for (final kind in RowKind.values.where((kind) => kind != RowKind.steps)) {
      await show(
        tester,
        RoomScope(
          room: const Room(step: RoomStep.middle),
          child: ButtonRow(
            kind: kind,
            actions: [
              for (final label in ['Play', 'Shuffle', 'More']) newAction(label),
            ],
          ),
        ),
      );

      expect(find.byType(ButtonTile), kind == RowKind.tiles ? findsNWidgets(3) : findsNothing);
      expect(find.byType(BroadButton), findsNothing);
      expect(tester.getCenter(find.text('Play')).dy, tester.getCenter(find.text('More')).dy);
    }
  });

  testWidgets('steps are below each other also with more room, with what they are about in a second line', (
    tester,
  ) async {
    for (final step in RoomStep.values) {
      await show(
        tester,
        RoomScope(
          room: Room(step: step),
          child: ButtonRow(
            kind: RowKind.steps,
            actions: [
              RowAction(label: 'Home', detail: 'http://10.0.0.2:8096', onSelect: () {}),
              RowAction(label: 'Other', isQuiet: true, onSelect: () {}),
            ],
          ),
        ),
      );

      final home = tester.getRect(find.text('Home\nhttp://10.0.0.2:8096', findRichText: true));
      expect(tester.getRect(find.text('Other')).top, greaterThan(home.bottom));
      expect(
        [for (final button in tester.widgetList<BroadButton>(find.byType(BroadButton))) button.isQuiet],
        [false, true],
      );
    }
  });
}

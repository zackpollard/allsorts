import 'dart:async';

import 'package:client/components/dialog.dart';
import 'package:client/components/focus_frame.dart';
import 'package:client/components/item_card.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/screens/books/place_bar.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/library_view.dart';
import 'package:client/screens/open_item.dart';
import 'package:client/screens/people_screen.dart';
import 'package:client/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'books_test.dart' show newBook, newStory, openBookOf;
import 'harness.dart';
import 'music_server.dart';
import 'photos_test.dart' as photos;

const _window = Size(1280, 800);
const _tab = LogicalKeyboardKey.tab;
const _shift = LogicalKeyboardKey.shiftLeft;

/// The name of the one thing that is highlighted. All of it is on the screen.
String _lit(WidgetTester tester) {
  final lit = <Element>[
    ...find.byWidgetPredicate((widget) => widget is FocusFrame && widget.isFocused).evaluate(),
    ...find
        .byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).color == Palette.focus,
        )
        .evaluate(),
  ].single;
  final box = lit.renderObject! as RenderBox;
  final place = MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
  expect((Offset.zero & _window).expandToInclude(place), Offset.zero & _window, reason: 'out of sight: $place');

  final card = lit.findAncestorWidgetOfExactType<ItemCard>();
  final texts = find.descendant(of: find.byElementPredicate((element) => element == lit), matching: find.byType(Text));
  return card?.item.name ??
      texts.evaluate().map((element) => (element.widget as Text).data).firstOrNull ??
      lit.findAncestorWidgetOfExactType<Semantics>()?.properties.label ??
      '?';
}

/// What Tab stops at, one after another. With [isBack], Shift is held.
Future<List<String>> _go(TestContext ctx, int count, {bool isBack = false}) async {
  final names = <String>[];
  for (var i = 0; i < count; i++) {
    await (isBack ? ctx.chord(_shift, _tab) : ctx.press([_tab]));
    names.add(_lit(ctx.tester));
  }
  return names;
}

void main() {
  Future<TestContext> start(
    WidgetTester tester, {
    Map<String, Object?> answers = const {},
    Size? window = _window,
  }) async {
    final ctx = TestContext(tester, answers);
    await ctx.start(window: window);
    return ctx;
  }

  BuildContext homeOf(WidgetTester tester) => tester.element(find.byType(HomeShell));

  testWidgets('from the page it goes to the bar, where only the open library is a stop, and back into the page', (
    tester,
  ) async {
    final ctx = await start(tester);
    expect(_lit(tester), 'Film 1');

    // Two rows start with the same film.
    expect(await _go(ctx, 5), ['Film 1', 'Z', 'Home', 'Film 1', 'Film 1']);
    expect(await _go(ctx, 5, isBack: true), ['Film 1', 'Home', 'Z', 'Film 1', 'Film 1']);
    await ctx.finish();
  });

  testWidgets('it opens the library that the arrows have just gone to', (tester) async {
    final ctx = await start(tester);

    await ctx.press([up]);
    await tester.sendKeyEvent(right);
    await tester.sendKeyEvent(_tab);
    await ctx.settle();

    expect(find.byType(LibraryView), findsOneWidget);
    expect(_lit(tester), isNot('Films'));
    await ctx.finish();
  });

  testWidgets('it goes through the buttons, the rows and the corner of a page', (tester) async {
    final ctx = await start(tester);
    openItem(homeOf(tester), BaseItemDto(newFilm(1)));
    await ctx.settle();
    expect(_lit(tester), 'Play');

    const stops = ['Watched', 'Favourite', 'More', 'Audio: English', 'Film 50', 'Z', 'Play'];
    expect(await _go(ctx, 8), [...stops, 'Watched']);
    expect(await _go(ctx, 8, isBack: true), ['Play', ...stops.reversed.skip(1), 'Play']);
    await ctx.finish();
  });

  testWidgets('it goes on as long as it is held, and not with Ctrl', (tester) async {
    final ctx = await start(tester);
    openItem(homeOf(tester), BaseItemDto(newFilm(1)));
    await ctx.settle();

    await ctx.chord(LogicalKeyboardKey.controlLeft, _tab);
    expect(_lit(tester), 'Play');
    await ctx.hold(_tab);

    expect(_lit(tester), 'More');
    await ctx.finish();
  });

  testWidgets('it goes from the buttons of an album to its songs, and to what is below', (tester) async {
    final ctx = await start(tester, answers: MusicServer().all());
    openItem(homeOf(tester), BaseItemDto(newAlbum(1)));
    await ctx.settle();

    expect(await _go(ctx, 4), ['Shuffle', 'Instant mix', 'Favourite', 'More']);
    await ctx.press([_tab]);
    expect(focusedSong(tester), 'Song 1');
    expect(await _go(ctx, 1), ['Album 2']);
    await ctx.chord(_shift, _tab);
    expect(focusedSong(tester), 'Song 1');
    await ctx.finish();
  });

  testWidgets('it brings the buttons of a book, and goes round them', (tester) async {
    final ctx = await openBookOf(tester, item: newBook('b1'), file: newStory(), window: _window);

    expect(await _go(ctx, 2), ['Contents', 'Text and colours']);
    await ctx.press([_tab]);
    expect(tester.widget<PlaceBar>(find.byType(PlaceBar)).focusNode.hasFocus, isTrue);
    expect(await _go(ctx, 1), ['Contents']);
    await ctx.finish();
  });

  testWidgets('it brings the buttons over a photo, which stay as long as it goes round them', (tester) async {
    final ctx = await photos.openLibrary(tester, window: _window);
    await ctx.press([right, right, select]);

    const buttons = ['Slideshow', 'Zoom', 'Favourite', 'Shuffle: Off', '5 seconds', 'Details'];
    expect(await _go(ctx, 8), [...buttons, ...buttons.take(2)]);
    await ctx.finish();
  });

  testWidgets('it goes on from the big button of the music', (tester) async {
    final ctx = await start(tester, answers: MusicServer().all());
    await ctx.playSongs(2);
    expect(_lit(tester), 'Pause');

    expect(await _go(ctx, 2), ['Next song', 'Repeat is off']);
    await ctx.finish();
  });

  testWidgets('it goes through the settings line by line, also where they go on below the window', (tester) async {
    final ctx = await start(tester);
    await ctx.openSettings('Playback');
    final options = tester.widget<OptionList<int>>(find.byType(OptionList<int>)).options;

    expect(await _go(ctx, options.length + 1), [
      ...options.skip(1).map((option) => option.label),
      'Z',
      options.first.label,
    ]);
    await ctx.finish();
  });

  testWidgets('it goes round a menu and the answers to a question, and leaves the page behind them alone', (
    tester,
  ) async {
    final ctx = await start(tester);
    unawaited(confirm(homeOf(tester), question: 'Go?', yes: 'Yes'));
    await ctx.settle();
    expect(await _go(ctx, 3), ['Cancel', 'Yes', 'Cancel']);
    await ctx.back();

    unawaited(
      showOptions(
        homeOf(tester),
        title: 'Which?',
        options: const [
          Option(value: 1, label: 'One'),
          Option(value: 2, label: 'Two'),
        ],
      ),
    );
    await ctx.settle();
    expect(await _go(ctx, 3), ['Two', 'One', 'Two']);
    await ctx.finish();
  });

  testWidgets('it goes from everyone to their button, and at last to where someone is added', (tester) async {
    final ctx = await start(tester);
    unawaited(managePeople(homeOf(tester)));
    await ctx.settle();

    expect(await _go(ctx, 3), ['More', '?', 'Z']);
    await ctx.press([_tab, enterKey]);
    expect(find.text('Set a PIN'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('it does nothing on a TV', (tester) async {
    final ctx = await start(tester, window: null);
    final focus = FocusManager.instance.primaryFocus;

    await ctx.press([_tab]);

    expect(FocusManager.instance.primaryFocus, focus);
    await ctx.finish();
  });
}

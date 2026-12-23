import 'package:client/components/letter_rail.dart';
import 'package:client/components/row_list.dart';
import 'package:client/components/tv_keyboard.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/music/song_list.dart';
import 'package:client/screens/photos/photo_grid.dart';
import 'package:client/screens/requests/season_choice.dart';
import 'package:client/theme.dart';
import 'package:core/core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'live_tv_server.dart' as live;
import 'music_server.dart';
import 'outside.dart';
import 'photos_test.dart' as photos;
import 'test_mouse.dart';

const _window = Size(1280, 800);

Future<TestContext> _openFilms(WidgetTester tester) async {
  final ctx = TestContext(tester, const {});
  await ctx.start(window: _window);
  await ctx.press([up, right, select]);
  return ctx;
}

Future<TestContext> _openSearch(WidgetTester tester) async {
  final ctx = TestContext(tester, const {});
  await ctx.start(window: _window);
  await ctx.press([up, left, select]);
  return ctx;
}

Future<TestContext> _openSongs(WidgetTester tester) async {
  final ctx = TestContext(tester, MusicServer(songs: 60).all());
  await ctx.start(window: _window);
  await ctx.openLibrary(tab: 5);
  return ctx;
}

Future<TestContext> _openSeasons(WidgetTester tester) async {
  final ctx = TestContext(tester, const {});
  await ctx.start(window: _window);
  chooseSeasons(
    tester.element(find.byType(HomeShell)),
    title: OutsideTitle(
      item: newOutsideSeries(),
      seasons: [for (var number = 1; number <= 5; number++) newOutsideSeason(number)],
      normal: const Report(),
      in4k: const Report(),
    ),
    me: me,
    allowance: const Allowance(),
    ticked: const [],
    canAsk4k: false,
  ).ignore();
  await ctx.settle();
  return ctx;
}

Future<TestContext> _openSettings(WidgetTester tester) async {
  final ctx = TestContext(tester, const {});
  await ctx.start(window: _window);
  await ctx.press([up, for (var i = 0; i < 12; i++) right, down]);
  return ctx;
}

void main() {
  Finder inside(Type list, String text) => find.descendant(of: find.byType(list), matching: find.text(text));

  final cases = <(String, Future<TestContext> Function(WidgetTester), List<Finder>)>[
    ('the letters beside a library', _openFilms, [inside(LetterRail, 'M'), inside(LetterRail, 'D')]),
    ('the keyboard', _openSearch, [inside(TvKeyboard, 'g'), inside(TvKeyboard, 'k')]),
    ('the seasons to ask for', _openSeasons, [find.text('Season 3'), find.text('Cancel')]),
    ('the settings', _openSettings, [find.text('Playback'), find.text('Subtitles')]),
    ('the songs', _openSongs, [find.text('Song 4'), find.text('Song 2')]),
  ];
  for (final (name, open, targets) in cases) {
    testWidgets('$name: the highlight follows the mouse', (tester) async {
      final ctx = await open(tester);
      final mouse = TestMouse(ctx);
      bool isMarked(Finder what) => tester.widgetList<Text>(what).any((text) => text.style?.color == Palette.onFocus);

      for (final target in targets) {
        final place = tester.getCenter(target);
        await mouse.pointAt(target);

        expect(isMarked(target), isTrue, reason: '$target');
        expect(tester.getCenter(target), place, reason: '$target moved');
        expect(mouse.cursor, SystemMouseCursors.click);
      }
      expect(isMarked(targets.first), isFalse);
      await ctx.finish();
    });
  }

  testWidgets('photos: the highlight follows the mouse, and the wheel', (tester) async {
    final ctx = await photos.openLibrary(tester, window: _window);
    final mouse = TestMouse(ctx);
    Finder tile(int index) => find.byType(PhotoTile).at(index);
    final place = tester.getCenter(tile(8));

    await mouse.pointAt(tile(8));
    expect(tester.widget<PhotoTile>(tile(8)).isFocused, isTrue);
    expect(tester.getCenter(tile(8)), place);
    await mouse.press(button: kSecondaryButton);
    expect(ctx.choices, isNotEmpty);
    await ctx.back();

    await mouse.moveTo(const Offset(4, 400));
    await mouse.scroll(2000);
    final before = photos.highlighted(tester)!;
    expect(
      tester.getCenter(find.byWidgetPredicate((it) => it is PhotoTile && it.isFocused)).dy,
      inInclusiveRange(0, 800),
    );
    await ctx.press([down]);

    int number(String name) => int.parse(name.split(' ').last);
    expect(number(photos.highlighted(tester)!), inInclusiveRange(number(before) + 1, number(before) + 12));
    await ctx.finish();
  });

  testWidgets('songs: the wheel takes the highlight along, and the other button has the menu', (tester) async {
    final ctx = await _openSongs(tester);
    final mouse = TestMouse(ctx);
    await mouse.moveTo(const Offset(4, 500));

    await mouse.scroll(1500);
    final song = focusedSong(tester)!;
    expect(
      tester.getCenter(find.byWidgetPredicate((it) => it is SongRow && it.isFocused)).dy,
      inInclusiveRange(0, 800),
    );
    expect(int.parse(song.split(' ').last), greaterThan(10));

    final shown = find.byType(SongRow).at(6);
    await mouse.click(shown, button: kSecondaryButton);
    expect(ctx.choices, contains('Instant mix'));
    await ctx.finish();
  });

  testWidgets('channels: the highlight follows the mouse, and the wheel', (tester) async {
    final server = live.LiveTvServer(tester, channels: 60);
    final ctx = await server.open(tab: LiveTvTab.channels, window: _window);
    final mouse = TestMouse(ctx);
    final place = tester.getCenter(find.text('Channel 5'));

    await mouse.pointAt(find.text('Channel 5'));
    expect(live.highlighted(tester), contains('Channel 5'));
    expect(tester.getCenter(find.text('Channel 5')), place);

    await mouse.moveTo(tester.getTopRight(find.byType(RowList)) + const Offset(-4, 200));
    await mouse.scroll(2000);
    final before = live.highlighted(tester)!;
    await ctx.press([down]);
    expect(live.highlighted(tester), isNot(before));
    expect(find.text('Channel 5'), findsNothing);
    await ctx.finish();
  });

  testWidgets('what the mouse only went over in the bar is not where the keys come back to', (tester) async {
    final ctx = await _openFilms(tester);
    final mouse = TestMouse(ctx);
    await mouse.pointAt(find.text('Genres'));
    await mouse.pointAt(find.text('Film 1'));

    await ctx.press([up, up, up, down]);

    expect(ctx.server.to('/Genres'), isEmpty);
    await ctx.finish();
  });

  testWidgets('the keys go on from the tab that the mouse points at', (tester) async {
    final ctx = await _openFilms(tester);
    final mouse = TestMouse(ctx);
    await mouse.pointAt(find.text('Genres'));

    await ctx.press([down]);

    expect(ctx.server.to('/Genres'), isNotEmpty);
    await ctx.finish();
  });
}

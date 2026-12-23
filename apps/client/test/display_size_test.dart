import 'package:client/components/button_row.dart';
import 'package:client/components/item_card.dart';
import 'package:client/components/item_heading.dart';
import 'package:client/components/load_view.dart';
import 'package:client/components/qr_view.dart';
import 'package:client/components/shelf_row.dart';
import 'package:client/components/tv_keyboard.dart';
import 'package:client/screens/player/subtitle_view.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'live_tv_server.dart';
import 'music_server.dart';

const _screen = Rect.fromLTWH(0, 0, 1200, 675);

/// An episode with everything that can stand above the rows of the home screen.
final _episode = {
  ...newFilm(1),
  'Type': 'Episode',
  'SeriesName': 'A series with quite a long name',
  'ParentIndexNumber': 1,
  'IndexNumber': 2,
  'CommunityRating': 7.5,
  'OfficialRating': 'PG',
  'Overview': 'A summary that is long enough for more than two lines. ' * 6,
};

Future<TestContext> _start(WidgetTester tester, DisplaySize size, [Map<String, Object?> answers = const {}]) async {
  final ctx = TestContext(tester, answers);
  PersonPreferences(ctx.platform.store, 's1/u1').displaySize.value = size;
  await ctx.start();
  return ctx;
}

void main() {
  testWidgets('everything grows when someone chooses a larger size, for them only', (tester) async {
    final ctx = await _start(tester, DisplaySize.normal);
    await ctx.openSettings('Display');
    double height() => tester.getRect(find.text('Text and picture size')).height;
    final before = height();

    await ctx.choose('Text and picture size');
    await ctx.choose('Largest');

    expect(height() / before, closeTo(1.28, 0.01));
    expect(ctx.isHighlighted('Text and picture size'), isTrue);
    expect(PersonPreferences(ctx.platform.store, 's1/u1').displaySize.value, DisplaySize.largest);
    expect(PersonPreferences(ctx.platform.store, 's1/u2').displaySize.value, DisplaySize.normal);
    await ctx.finish();
  });

  for (final size in DisplaySize.values) {
    testWidgets('the first row of the home fits under its heading in the size ${size.name}', (tester) async {
      final ctx = await _start(tester, size, {
        'GET /UserItems/Resume': newPage([_episode]),
      });

      final heading = tester.getRect(find.byType(ItemHeading));
      final row = tester.getRect(find.byType(ShelfTitle).first);
      final card = tester.getRect(find.byType(ItemCard).first);
      expect(find.descendant(of: find.byType(ItemHeading), matching: find.text('Film 1')), findsOneWidget);
      expect(heading.bottom, lessThanOrEqualTo(row.top));
      expect(card.bottom, lessThanOrEqualTo(_screen.bottom));
      await ctx.finish();
    });

    testWidgets('all keys of the search are on the screen in the size ${size.name}', (tester) async {
      final ctx = await _start(tester, size);

      await ctx.press([up, left]);

      expect(tester.getRect(find.byType(TvKeyboard)).bottom, lessThanOrEqualTo(_screen.bottom));
      await ctx.finish();
    });

    testWidgets('the code for signing in and what to do with it fit in the size ${size.name}', (tester) async {
      final ctx = await _start(tester, size, {
        'GET /System/Info/Public': {
          'Id': 's1',
          'ServerName': 'Home',
          'Version': '12.4.0',
          'StartupWizardCompleted': true,
        },
        'GET /QuickConnect/Enabled': true,
        'POST /QuickConnect/Initiate': {'Code': '482913', 'Secret': 'x'},
        'GET /QuickConnect/Connect': {'Authenticated': false},
      });

      await ctx.press([up, left, left, select]);
      await ctx.choose('Add someone');
      await ctx.press([select]);

      expect(find.text('482 913'), findsOneWidget);
      expect(tester.takeException(), isNull);
      for (final part in [find.byType(QrView), find.textContaining('Scan this with your phone')]) {
        expect(tester.getRect(part).bottom, lessThanOrEqualTo(_screen.bottom));
      }
      await ctx.finish();
    });

    testWidgets('a song without words fits beside its cover in the size ${size.name}', (tester) async {
      final ctx = await _start(tester, size, MusicServer(songs: 1).all());

      // What does not fit would fail the test by itself.
      await ctx.playSongs(1);

      expect(find.text('Song 1'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('a song that plays fits beside its words in the size ${size.name}', (tester) async {
      final ctx = await _start(
        tester,
        size,
        MusicServer(
          songs: 1,
          answers: {
            'GET /Items/s1': newSong(1, extra: {'HasLyrics': true}),
            'GET /Audio/s1/Lyrics': {
              'Lyrics': [
                {'Text': 'Out on the water', 'Start': 0},
              ],
            },
          },
        ).all(),
      );

      await ctx.playSongs(1);

      expect(find.text('Out on the water'), findsOneWidget);
      await ctx.finish();
    });
  }

  testWidgets('what went wrong with a channel stays above its name in the largest size', (tester) async {
    final server = LiveTvServer(tester, answers: const {'POST /Items/c1/PlaybackInfo': 500});
    PersonPreferences(server.context.platform.store, 's1/u1').displaySize.value = DisplaySize.largest;
    final ctx = await server.open();

    await ctx.press([select]);
    await ctx.settle(const Duration(seconds: 5));

    final buttons = tester.getRect(find.descendant(of: find.byType(ErrorPanel), matching: find.byType(ButtonRow)));
    expect(buttons.bottom, lessThan(tester.getRect(find.text('1   Channel 1')).top));
    await ctx.finish();
  });

  testWidgets('subtitles break at the same words in every size', (tester) async {
    final widths = <double>[];
    for (final size in DisplaySize.values) {
      final ctx = await _start(tester, size);
      await ctx.openSettings('Subtitles');
      final example = find.byType(SubtitleView);
      widths.add(
        tester.getSize(find.descendant(of: example, matching: find.byType(Stack)).first).width /
            tester.getSize(example).width,
      );
      await ctx.finish();
    }

    expect(widths.toSet().single, closeTo(0.69, 0.01));
  });
}

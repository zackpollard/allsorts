import 'package:client/components/avatar.dart';
import 'package:client/components/button_row.dart';
import 'package:client/components/item_card.dart';
import 'package:client/components/item_heading.dart';
import 'package:client/components/load_view.dart';
import 'package:client/components/qr_view.dart';
import 'package:client/components/shelf_row.dart';
import 'package:client/components/tv_keyboard.dart';
import 'package:client/icons.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/music/music_sign.dart';
import 'package:client/screens/open_item.dart';
import 'package:client/screens/player/subtitle_view.dart';
import 'package:core/core.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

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

/// Whether nothing of [text] had to be left out.
bool _isWhole(WidgetTester tester, String text) =>
    !tester.renderObject<RenderParagraph>(find.text(text)).didExceedMaxLines;

Rect _rectOf(Element element) {
  final box = element.renderObject! as RenderBox;
  return MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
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

  for (final (size, typeface) in [
    for (final size in DisplaySize.values)
      for (final typeface in Typeface.values) (size, typeface),
  ]) {
    final look = 'in the size ${size.name} and the ${typeface.name} typeface';

    testWidgets('lists have room for their name and buttons beside the corner $look', (tester) async {
      final ctx = await _start(tester, size, {
        ...songAnswers,
        'GET /Items': newPage([for (var i = 0; i < 60; i++) newFilm(i)], total: 1240),
      });
      ctx.session.preferences.typeface.value = typeface;
      final home = tester.element(find.byType(HomeShell));
      void check(String name, {required Finder beside}) {
        expect(_isWhole(tester, name), isTrue, reason: '$name is cut off');
        final corner = tester.getRect(beside.last);
        for (final part in [find.text(name), find.byIcon(AppIcons.surprise), find.text('Favourites')]) {
          expect(part.evaluate().any((part) => _rectOf(part).overlaps(corner)), isFalse);
        }
      }

      const films = ItemQuery(kinds: [BaseItemKind.movie], sort: ItemSort.added);
      for (final (name, open) in [
        ('Adventure', () => openList(home, title: 'Adventure', query: films)),
        ('Ada Moor · Films', () => openList(home, title: 'Ada Moor · Films', query: films)),
        (
          'Autumn walks',
          () => openItem(home, BaseItemDto.of(id: 'p1', name: 'Autumn walks', type: BaseItemKind.photoAlbum)),
        ),
      ]) {
        open();
        await ctx.settle();
        check(name, beside: find.byType(OwnAvatar));
      }
      await ctx.playSongs(1);
      await ctx.back();
      for (final name in ['Autumn walks', 'Ada Moor · Films', 'Adventure']) {
        check(name, beside: find.byType(MusicSign));
        await ctx.back();
      }
      await ctx.finish();
    });

    testWidgets('the page of a series recording names what is planned $look', (tester) async {
      final server = LiveTvServer(tester);
      final rule = {'Id': 's1', 'Name': 'Night Boat', 'ChannelName': 'Channel 2'};
      server.context.server.answers.addAll({
        'GET /LiveTv/SeriesTimers': newPage([rule]),
        'GET /LiveTv/SeriesTimers/s1': rule,
        'GET $timersPath': newPage([
          newTimer(server, '2-2', extra: {'SeriesTimerId': 's1', 'Name': 'A place by the water'}),
        ]),
      });
      PersonPreferences(server.context.platform.store, 's1/u1')
        ..displaySize.value = size
        ..typeface.value = typeface;
      final ctx = await server.open(tab: LiveTvTab.series);

      await ctx.press([select]);

      for (final text in ['A place by the water', 'Leave out episodes you have', "Don't record the series"]) {
        expect(_isWhole(tester, text), isTrue, reason: '$text is cut off');
      }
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

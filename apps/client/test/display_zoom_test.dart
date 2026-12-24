import 'package:client/components/artwork_image.dart';
import 'package:client/components/avatar.dart';
import 'package:client/components/backdrop.dart';
import 'package:client/components/button_row.dart';
import 'package:client/components/item_card.dart';
import 'package:client/components/item_heading.dart';
import 'package:client/components/load_view.dart';
import 'package:client/components/qr_view.dart';
import 'package:client/components/row_list.dart';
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

/// On a TV.
const _zooms = [80, 100, 110, 125];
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

Future<TestContext> _start(WidgetTester tester, int zoom, [Map<String, Object?> answers = const {}]) async {
  final ctx = TestContext(tester, answers);
  PersonPreferences(ctx.platform.store, 's1/u1').zoom.value = zoom;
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
  testWidgets('everything grows when someone chooses a higher level, for them only', (tester) async {
    final ctx = await _start(tester, DisplayZoom.usual);
    await ctx.openSettings('Display');
    double height() => tester.getRect(find.text('Text and picture size')).height;
    final before = height();

    await ctx.choose('Text and picture size');
    await ctx.choose('125%');

    expect(height() / before, closeTo(1.25, 0.01));
    expect(ctx.isHighlighted('Text and picture size'), isTrue);
    expect(PersonPreferences(ctx.platform.store, 's1/u1').zoom.value, 125);
    expect(PersonPreferences(ctx.platform.store, 's1/u2').zoom.value, 100);
    await ctx.finish();
  });

  testWidgets('at a desk the level belongs to the computer, whoever uses it', (tester) async {
    final ctx = TestContext(tester, const {});
    PersonPreferences(ctx.platform.store, 's1/u1').zoom.value = 80;
    await ctx.start(window: const Size(1920, 1080));
    await ctx.openSettings('Display');
    expect(find.text('Automatic'), findsOneWidget);

    await ctx.choose('Text and picture size');
    await ctx.choose('150%');

    expect(DevicePreferences(ctx.platform.store).zoom.value, 150);
    expect(PersonPreferences(ctx.platform.store, 's1/u1').zoom.value, 80);
    await ctx.finish();
  });

  testWidgets('the settings offer what the window has room for at that moment', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(window: const Size(1920, 1080));
    await ctx.openSettings('Display');
    await ctx.choose('Text and picture size');
    expect(ctx.choices, ['Automatic', for (final level in DisplayZoom.levels) '$level%']);
    await ctx.choose('250%');

    tester.view.physicalSize = const Size(700, 900);
    await ctx.settle();
    expect(find.text('250%'), findsOneWidget);
    await ctx.press([select]);

    expect(ctx.choices, [
      'Automatic',
      '60%',
      '70%',
      '80%',
      '90%',
      '100%',
      '110%',
      '125%',
      '150%',
      '175%',
      '200%',
      '250%',
    ]);
    await ctx.finish();
  });

  for (final (name, keys) in [
    ('a row', [down, for (var i = 0; i < 10; i++) right]),
    ('a library', [up, right, select, for (var i = 0; i < 9; i++) down]),
  ]) {
    testWidgets('a change of level leaves the highlight on its title and on the screen in $name', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start(window: const Size(1920, 1080));
      await ctx.press(keys);
      final highlighted = find.byWidgetPredicate((widget) => widget is ItemCard && widget.isFocused);
      String? title() => tester.widget<ItemCard>(highlighted).item.name;
      final before = title();
      void expectInPlace() {
        expect(title(), before);
        final card = tester.getRect(highlighted);
        final screen = const Rect.fromLTWH(0, 0, 1920, 1080).inflate(1);
        expect(screen.expandToInclude(card), screen, reason: '$card is off the screen');
      }

      for (final zoom in [175, 60, 100]) {
        ctx.services.preferences.zoom.value = zoom;
        await ctx.settle();
        expectInPlace();

        await ctx.press([select]);
        ctx.services.preferences.zoom.value = 125;
        await ctx.settle();
        await ctx.back();
        expectInPlace();
      }
      await ctx.finish();
    });
  }

  testWidgets('the picture behind a page is the same, and as large, at every level', (tester) async {
    final film = newFilm(
      3,
      extra: {
        'BackdropImageTags': ['b1'],
      },
    );
    final ctx = TestContext(tester, {
      'GET /Items/Latest': [film],
      'GET /Items/m3': film,
    });
    final pictures = ctx.servePictures();
    await ctx.start(window: const Size(1920, 1080));
    await ctx.press([down, select]);

    for (final zoom in [100, 60, 150]) {
      ctx.services.preferences.zoom.value = zoom;
      await ctx.settle();

      final picture = find.descendant(of: find.byType(Backdrop), matching: find.byType(ArtworkImage));
      expect(tester.getRect(picture), rectMoreOrLessEquals(const Rect.fromLTRB(480, 0, 1920, 810), epsilon: 1));
    }
    final asked = pictures.requests.where((uri) => uri.path.contains('Backdrop'));
    expect(asked.map((uri) => uri.queryParameters['fillWidth']).toSet(), {'1520'});
    await ctx.finish();
  });

  testWidgets('posters are not fetched again for a few points more', (tester) async {
    final film = newFilm(
      5,
      extra: {
        'ImageTags': {'Primary': 'p5'},
      },
    );
    final ctx = TestContext(tester, {
      'GET /Items/Latest': [film],
    });
    final pictures = ctx.servePictures();
    await ctx.start();
    Set<String?> widths() => {for (final uri in pictures.requests) uri.queryParameters['fillWidth']};

    for (final zoom in [80, 90, 110]) {
      ctx.session.preferences.zoom.value = zoom;
      await ctx.settle();
    }
    expect(widths(), {'240'});

    ctx.session.preferences.zoom.value = 125;
    await ctx.settle();
    expect(widths(), {'240', '320'});
    await ctx.finish();
  });

  for (final zoom in _zooms) {
    testWidgets('the first row of the home fits under its heading at $zoom %', (tester) async {
      final ctx = await _start(tester, zoom, {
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

    testWidgets('all keys of the search are on the screen at $zoom %', (tester) async {
      final ctx = await _start(tester, zoom);

      await ctx.press([up, left]);

      expect(tester.getRect(find.byType(TvKeyboard)).bottom, lessThanOrEqualTo(_screen.bottom));
      await ctx.finish();
    });

    testWidgets('the code for signing in and what to do with it fit at $zoom %', (tester) async {
      final ctx = await _start(tester, zoom, {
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

    testWidgets('a song without words fits beside its cover at $zoom %', (tester) async {
      final ctx = await _start(tester, zoom, MusicServer(songs: 1).all());

      // What does not fit would fail the test by itself.
      await ctx.playSongs(1);

      expect(find.text('Song 1'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('a song that plays fits beside its words at $zoom %', (tester) async {
      final ctx = await _start(
        tester,
        zoom,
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

  for (final (zoom, typeface) in [
    for (final zoom in _zooms)
      for (final typeface in Typeface.values) (zoom, typeface),
  ]) {
    final look = 'at $zoom % and the ${typeface.name} typeface';

    testWidgets('lists have room for their name and buttons beside the corner $look', (tester) async {
      final ctx = await _start(tester, zoom, {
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
        ..zoom.value = zoom
        ..typeface.value = typeface;
      final ctx = await server.open(tab: LiveTvTab.series);

      await ctx.press([select]);

      for (final text in ['A place by the water', 'Leave out episodes you have', "Don't record the series"]) {
        expect(_isWhole(tester, text), isTrue, reason: '$text is cut off');
      }
      await ctx.finish();
    });
  }

  for (final tab in [LiveTvTab.channels, LiveTvTab.schedule]) {
    testWidgets('rows go from one side of the page to the other on a TV at 100 %, as in ${tab.name}', (tester) async {
      final server = LiveTvServer(tester);
      server.context.server.answers['GET $timersPath'] = newPage([newTimer(server, '2-2')]);
      final ctx = await server.open(tab: tab);

      final rows = tester.getRect(find.descendant(of: find.byType(RowList), matching: find.byType(ListView)));
      expect(_screen.right - rows.right, closeTo(rows.left, 0.01));
      await ctx.finish();
    });
  }

  testWidgets('what went wrong with a channel stays above its name at the largest level', (tester) async {
    final server = LiveTvServer(tester, answers: const {'POST /Items/c1/PlaybackInfo': 500});
    PersonPreferences(server.context.platform.store, 's1/u1').zoom.value = _zooms.last;
    final ctx = await server.open();

    await ctx.press([select]);
    await ctx.settle(const Duration(seconds: 5));

    final buttons = tester.getRect(find.descendant(of: find.byType(ErrorPanel), matching: find.byType(ButtonRow)));
    expect(buttons.bottom, lessThan(tester.getRect(find.text('1   Channel 1')).top));
    await ctx.finish();
  });

  testWidgets('subtitles break at the same words at every level', (tester) async {
    final widths = <double>[];
    for (final zoom in _zooms) {
      final ctx = await _start(tester, zoom);
      await ctx.openSettings('Subtitles');
      final example = find.byType(SubtitleView);
      widths.add(
        tester.getRect(find.descendant(of: example, matching: find.byType(Stack)).first).width /
            tester.getRect(example).width,
      );
      await ctx.finish();
    }

    expect(widths, everyElement(closeTo(0.69, 0.01)));
  });
}

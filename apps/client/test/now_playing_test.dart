import 'dart:async';

import 'package:client/components/button_row.dart';
import 'package:client/components/item_card.dart';
import 'package:client/components/line_mouse.dart';
import 'package:client/components/load_view.dart';
import 'package:client/components/pressable.dart';
import 'package:client/components/reading_page.dart';
import 'package:client/components/volume.dart';
import 'package:client/components/way_back.dart';
import 'package:client/constants.dart';
import 'package:client/format.dart';
import 'package:client/i18n.dart';
import 'package:client/icons.dart';
import 'package:client/platform/platform.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/music/cover.dart';
import 'package:client/screens/music/lyrics_panel.dart';
import 'package:client/screens/music/music_rest.dart';
import 'package:client/screens/music/music_settings.dart';
import 'package:client/screens/music/now_playing_screen.dart';
import 'package:client/screens/music/queue_panel.dart';
import 'package:client/screens/music/transport.dart';
import 'package:client/screens/open_item.dart';
import 'package:client/screens/play_item.dart';
import 'package:client/screens/player/offer_view.dart';
import 'package:client/screens/player_screen.dart';
import 'package:client/screens/screen_corner.dart';
import 'package:client/screens/screensaver.dart';
import 'package:client/screens/search_view.dart';
import 'package:client/screens/settings/settings_view.dart';
import 'package:core/core.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'music_server.dart';
import 'test_mouse.dart';

const _window = Size(1280, 800);

/// Plays some songs, with the screen for that open.
Future<TestContext> _listen(
  WidgetTester tester, {
  int songs = 3,
  int start = 0,
  Map<String, Object?> answers = const {},
  Size? window,
  void Function(FakePlatform platform)? prepare,
}) async {
  final ctx = TestContext(tester, MusicServer(songs: songs, answers: answers).all());
  prepare?.call(ctx.platform);
  await ctx.start(window: window);
  await ctx.playSongs(songs, start: start);
  return ctx;
}

/// Words for songs one and two. The third has none.
final _lyrics = {
  for (var i = 1; i <= 2; i++) 'GET /Items/s$i': newSong(i, extra: {'HasLyrics': true}),
  'GET /Audio/s1/Lyrics': {
    'Lyrics': [
      for (final (index, text) in ['Out on the water', 'Under the lamp', 'Home by the morning'].indexed)
        {'Text': text, 'Start': Duration(seconds: 10 * (index + 1)).inTicks},
    ],
  },
  'GET /Audio/s2/Lyrics': {
    'Lyrics': [
      for (var i = 1; i <= 40; i++) {'Text': 'Line $i without a time'},
    ],
  },
};

/// A file of an audiobook.
Map<String, Object?> _newPart(int number) => newSong(number, extra: {'Type': 'AudioBook', 'Album': 'Song $number'});

/// The button under the remote.
String? _button(WidgetTester tester) => find.byType(TransportRow).evaluate().isEmpty
    ? null
    : [
        for (final label in ['Lyrics', 'No lyrics', 'Queue', 'Pause', 'Play', 'Next song', 'Previous song', 'More'])
          if (find.descendant(of: find.byType(TransportRow), matching: find.text(label)).evaluate().isNotEmpty) label,
      ].firstOrNull;

/// Goes from Pause to another button and takes it.
Future<void> _use(TestContext ctx, int steps) =>
    ctx.press([for (var i = 0; i < steps.abs(); i++) steps < 0 ? left : right, select]);

const _toLyrics = -4;
const _toQueue = -3;
const _toMore = 4;

List<String?> _queue(TestContext ctx) => [
  for (final entry in ctx.session.player.queue.state.value.entries) entry.item.name,
];

/// Fails when anything is asked of it.
class _OtherDevice extends Fake implements PlaybackDirector {}

void main() {
  for (final (canvas, alone, besideQueue) in const [
    (Size(1280, 720), 430.0, 350.0),
    (Size(1600, 900), 610.0, 530.0),
    (Size(1024, 576), 286.0, 206.0),
    // No higher than twice that of a TV, and only as far as there is room for the words.
    (Size(3440, 1440), 860.0, 700.0),
    (Size(1000, 1000), 268.0, 1000 / 3),
  ]) {
    testWidgets('the cover fits a canvas of ${canvas.width} x ${canvas.height}', (tester) async {
      final ctx = TestContext(tester, MusicServer(songs: 1).all());
      ctx.services.preferences.zoom.value = DisplayZoom.usual;
      await ctx.start(window: canvas);
      await ctx.playSongs(1);
      final cover = find.byType(Cover);

      expect(tester.getSize(cover), Size.square(alone));

      await _use(ctx, _toQueue);
      expect(tester.getSize(cover).width, moreOrLessEquals(besideQueue));
      expect(tester.getRect(find.byType(QueuePanel)).left, greaterThan(tester.getRect(cover).right));
      await ctx.finish();
    });
  }

  for (final window in const [Size(853, 480), Size(1000, 600)]) {
    testWidgets('everything has a place of its own in a window of ${window.width} x ${window.height}', (tester) async {
      final ctx = await _listen(tester, songs: 3, window: window);
      Rect rectOf(IconData icon) =>
          tester.getRect(find.ancestor(of: find.byIcon(icon), matching: find.byType(Pressable)).first);
      final volume = tester.getRect(find.byType(VolumeControl));

      expect(rectOf(AppIcons.more).right, lessThanOrEqualTo(volume.left));
      expect(rectOf(AppIcons.queue).left, greaterThan(0));
      expect(volume.center.dy, moreOrLessEquals(rectOf(AppIcons.pause).top + 36));
      expect(tester.getRect(find.byType(Cover)).right, lessThan(tester.getRect(find.text('Song 1')).left));

      await _use(ctx, _toQueue);
      expect(tester.getSize(find.byType(QueuePanel)).width, greaterThan(window.width / 3));

      await ctx.press([left]);
      final words = tester.renderObject<RenderParagraph>(
        find.descendant(of: find.text('No lyrics for this song'), matching: find.byType(RichText)),
      );
      final box = words.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 23)).single.toRect();
      expect(words.localToGlobal(box.topLeft).dx, greaterThan(0));
      await ctx.finish();
    });
  }

  testWidgets('opens with the music, and closes when it is over', (tester) async {
    final ctx = await _listen(tester, songs: 1);
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    expect(find.text('Song 1'), findsOneWidget);
    expect(find.text('MP3   44.1 kHz   192 kbps'), findsOneWidget);
    expect(_button(tester), 'Pause');

    await ctx.finishSong();

    expect(find.byType(NowPlayingScreen), findsNothing);
    expect(find.byType(ScreenCorner), findsWidgets);
    await ctx.finish();
  });

  testWidgets('does not mind that a film has come after the music before anybody saw it', (tester) async {
    final ctx = TestContext(tester, MusicServer(songs: 1).all());
    ctx.platform.whileHidden = WhileHidden.music;
    await ctx.start();
    hideApp(tester);
    // Nothing is drawn meanwhile.
    unawaited(ctx.session.player.play(BaseItemDto(newSong(1))));
    await tester.idle();
    expect(ctx.session.music.song.value, isNotNull);
    unawaited(ctx.session.player.play(BaseItemDto(newFilm(1))));
    await tester.idle();
    expect(ctx.session.music.song.value, isNull);

    showApp(tester);
    await ctx.settle();

    expect(find.byType(PlayerScreen), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('stays behind a film that comes after the music until that covers it', (tester) async {
    final ctx = await _listen(tester);
    final page = ModalRoute.of(tester.element(find.byType(NowPlayingScreen)))!;

    unawaited(ctx.session.player.play(BaseItemDto(newFilm(1))));
    await tester.pump();
    await tester.pump(routeDuration ~/ 2);

    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(page.animation!.isCompleted, isTrue);
    await ctx.settle();
    await ctx.session.player.stop();
    await ctx.settle();
    expect(find.byType(HomeShell), findsOneWidget);
    expect(find.byType(NowPlayingScreen), findsNothing);
    await ctx.finish();
  });

  testWidgets('asks before the sleep timer stops the music', (tester) async {
    final ctx = await _listen(tester);
    await _use(ctx, _toMore);
    await ctx.choose('Sleep timer');
    expect(ctx.choices.last, 'At the end of this song');
    await ctx.choose('30 minutes');
    final sleep = ctx.session.player.sleep;
    expect(sleep.left!.inMinutes, 29);

    sleep.stopIn(const Duration(seconds: 58));
    await ctx.settle();
    await ctx.shoot('sleep_music');
    await ctx.press([down, down]);
    expect(_button(tester), 'More');
    await ctx.press([up, up, select]);
    expect(sleep.left!.inMinutes, 10);
    expect(_button(tester), 'More', reason: 'the remote is back where it was');

    sleep.stopIn(const Duration(seconds: 2));
    await ctx.settle(const Duration(seconds: 4));
    expect(find.byType(NowPlayingScreen), findsNothing);
    await ctx.finish();
  });

  testWidgets('keeps clear of what a tablet has at the top and the bottom', (tester) async {
    const edges = EdgeInsets.only(top: 80, bottom: 70);
    final ctx = TestContext(tester, MusicServer(songs: 1).all());
    await ctx.start(phone: const Size(820, 1180), edges: edges);
    await ctx.playSongs(1);
    ctx.session.player.sleep.stopIn(const Duration(seconds: 58));
    await ctx.settle();

    expect(tester.getRect(find.byType(OfferView)).top, greaterThan(tester.getRect(find.byType(BackArrow)).bottom));
    expect(tester.getRect(find.byType(BackArrow)).top, greaterThan(edges.top));
    expect(tester.getRect(find.byType(ButtonRow).last).bottom, lessThanOrEqualTo(1180 - edges.bottom));
    await ctx.finish();
  });

  testWidgets('leaves how loud it is to a tablet, which has keys for that', (tester) async {
    final ctx = TestContext(tester, MusicServer(songs: 1).all());
    await ctx.start(phone: const Size(820, 1180));

    await ctx.playSongs(1);

    expect(find.byType(VolumeControl), findsNothing);
    await ctx.finish();
  });

  testWidgets('says anywhere else that the sleep timer is about to stop the music', (tester) async {
    final ctx = await _listen(tester);
    await ctx.back();

    ctx.session.player.sleep.stopIn(const Duration(seconds: 58));
    await ctx.settle();

    expect(find.text('Stops in 0:58'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('goes on with the next song', (tester) async {
    final ctx = await _listen(tester);

    await ctx.finishSong();

    expect(find.text('Song 2'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('says why there is no sound, and tries again', (tester) async {
    final ctx = await _listen(tester, songs: 1, answers: const {'POST /Items/s1/PlaybackInfo': 500});
    await ctx.settle();
    await ctx.shoot('music-failed');
    expect(find.text("This can't be played"), findsOneWidget);
    expect(_button(tester), 'Play');

    ctx.server.answers['POST /Items/s1/PlaybackInfo'] = {
      'PlaySessionId': 'p',
      'MediaSources': newSong(1)['MediaSources'],
    };
    await ctx.press([select]);

    expect(find.text("This can't be played"), findsNothing);
    expect(_button(tester), 'Pause');
    await ctx.finish();
  });

  testWidgets('leaves out what makes no sense for an audiobook, and loads the lists again after it', (tester) async {
    final parts = {for (var i = 1; i <= 2; i++) 'GET /Items/s$i': _newPart(i)};
    final ctx = await _listen(tester, songs: 2, answers: parts);
    final revision = ctx.session.library.revision.value;

    TransportRow row() => tester.widget(find.byType(TransportRow));
    expect(row().buttons.map((button) => button.label), [
      'Queue',
      'Previous',
      'Pause',
      'Next',
      'Speed',
      'Add to favourites',
      'More',
    ]);
    expect(find.text('Song 1'), findsOneWidget);
    await ctx.press([right, right, right, right, select]);
    expect(find.text('Instant mix'), findsNothing);
    await ctx.choose('Stop');

    expect(find.byType(NowPlayingScreen), findsNothing);
    expect(ctx.session.library.revision.value, greaterThan(revision));
    await ctx.finish();
  });

  testWidgets('keeps the highlight in its place when an audiobook follows a song', (tester) async {
    final ctx = await _listen(tester, songs: 2, answers: {'GET /Items/s2': _newPart(2)});

    await ctx.finishSong();

    expect(find.text('Song 2'), findsOneWidget);
    expect(tester.widget<TransportRow>(find.byType(TransportRow)).buttons, hasLength(7));
    expect(_button(tester), 'Pause');
    await ctx.finish();
  });

  testWidgets('says so to someone who may not play anything', (tester) async {
    final ctx = await _listen(
      tester,
      answers: const {
        'GET /Users/Me': {
          'Id': 'u1',
          'Policy': {'EnableMediaPlayback': false},
        },
      },
    );

    expect(find.text(t('player_error_not_allowed')), findsOneWidget);
    expect(ctx.platform.player.sessions, isEmpty);
    await ctx.finish();
  });

  testWidgets('seeks along the line above the buttons', (tester) async {
    final ctx = await _listen(tester);
    await ctx.playUntil(const Duration(seconds: 30));

    await ctx.press([up, right]);

    expect(ctx.playing.log, contains('seek 40'));
    await ctx.finish();
  });

  group('a mouse on the line', () {
    final line = find.byType(LineMouse);
    Iterable<String> jumps(TestContext ctx) => ctx.playing.log.where((entry) => entry.startsWith('seek'));

    Offset placeAt(WidgetTester tester, double share) {
      final box = tester.getRect(line);
      return Offset(box.left + box.width * share, box.center.dy);
    }

    testWidgets('says where it is, takes the song along, and goes there once', (tester) async {
      final ctx = await _listen(tester, window: _window);
      final mouse = TestMouse(ctx);
      await mouse.moveTo(placeAt(tester, 0.5));
      final half = formatClock(songLength ~/ 2);
      expect(find.widgetWithText(LineLabel, half), findsOneWidget);

      final hand = await mouse.hold(placeAt(tester, 0.2));
      await hand.moveTo(placeAt(tester, 0.4));
      await hand.moveTo(placeAt(tester, 0.5));
      expect(jumps(ctx), isEmpty);
      // Beside the line as well.
      expect(find.text(half), findsNWidgets(2));
      await hand.release();

      expect(jumps(ctx), ['seek ${songLength.inSeconds ~/ 2}']);
      await ctx.press([right]);
      expect(jumps(ctx), hasLength(2), reason: 'the arrows go on from there');
      await ctx.finish();
    });

    testWidgets('leaves the song where it is with Escape', (tester) async {
      final ctx = await _listen(tester, window: _window);
      final mouse = TestMouse(ctx);

      final hand = await mouse.hold(placeAt(tester, 0.5));
      await ctx.press([LogicalKeyboardKey.escape]);
      await hand.release();

      expect(jumps(ctx), isEmpty);
      expect(find.byType(NowPlayingScreen), findsOneWidget);
      await ctx.finish();
    });
  });

  group('an audiobook', () {
    Map<String, Object?> newBook({int chapters = 3}) => {
      ..._newPart(1),
      'Chapters': [
        for (var i = 0; i < chapters; i++)
          {'Name': 'Part ${i + 1}', 'StartPositionTicks': Duration(minutes: i).inTicks},
      ],
    };

    testWidgets('has its chapters, and goes to the chosen one', (tester) async {
      final ctx = await _listen(tester, songs: 1, answers: {'GET /Items/s1': newBook()});
      await ctx.playUntil(const Duration(seconds: 70));

      await _use(ctx, -3);
      expect(ctx.isHighlighted('Part 2'), isTrue);
      expect(find.text('1:00'), findsOneWidget);
      await ctx.press([down, select]);

      expect(ctx.playing.log.last, 'seek 120');
      await ctx.finish();
    });

    testWidgets('names them above its line, and a click finds where they begin', (tester) async {
      final ctx = await _listen(tester, songs: 1, answers: {'GET /Items/s1': newBook()}, window: _window);
      final line = tester.getRect(find.byType(LineMouse));
      final mouse = TestMouse(ctx);

      await mouse.moveTo(line.center);
      expect(find.widgetWithText(LineLabel, '1:30   Part 2'), findsOneWidget);
      await mouse.moveTo(line.centerLeft + Offset(line.width / 3 - 3, 0));
      await mouse.press();

      expect(ctx.playing.log.last, 'seek 60');
      await ctx.finish();
    });

    testWidgets('leaves chapters out when there is only one', (tester) async {
      final ctx = await _listen(tester, songs: 1, answers: {'GET /Items/s1': newBook(chapters: 1)});

      expect(find.bySemanticsLabel(t('chapters')), findsNothing);
      await ctx.finish();
    });

    testWidgets('plays faster, and says so when the device cannot', (tester) async {
      final ctx = await _listen(tester, songs: 1, answers: {'GET /Items/s1': newBook()});

      await _use(ctx, 2);
      await ctx.press([down, select]);
      expect(ctx.playing.log.last, 'speed 1.5');
      expect(find.text('Speed  ·  1.5×'), findsOneWidget);

      ctx.playing.canSetSpeed = false;
      await ctx.press([select, down, select]);
      expect(find.text(t('player_notice_speed')), findsOneWidget);
      expect(find.text('Speed'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('leaves the speed alone where someone else decides about playing', (tester) async {
      final ctx = await _listen(tester, songs: 1, answers: {'GET /Items/s1': newBook()});
      expect(find.bySemanticsLabel(t('speed')), findsOneWidget);

      ctx.session.player.director = _OtherDevice();
      await _use(ctx, -2);

      expect(find.byType(QueuePanel), findsOneWidget);
      expect(find.bySemanticsLabel(t('speed')), findsNothing);
      await ctx.finish();
    });
  });

  testWidgets('marks a favourite', (tester) async {
    final ctx = await _listen(
      tester,
      answers: const {
        'POST /UserFavoriteItems/s1': {'IsFavorite': true},
      },
    );

    await _use(ctx, 3);

    expect(ctx.server.changes, ['POST /UserFavoriteItems/s1']);
    expect(find.text('Remove from favourites'), findsOneWidget);
    await ctx.finish();
  });

  group('lyrics', () {
    testWidgets('follow the song, and jump to a chosen line', (tester) async {
      final ctx = await _listen(tester, answers: _lyrics);
      expect(find.byType(LyricsPanel), findsOneWidget);
      await ctx.playUntil(const Duration(seconds: 11));
      expect(_strength(tester, 'Out on the water'), greaterThan(_strength(tester, 'Under the lamp')));
      await ctx.playUntil(const Duration(seconds: 21));
      expect(_strength(tester, 'Under the lamp'), greaterThan(_strength(tester, 'Out on the water')));

      await ctx.press([up, up, down, select]);

      expect(ctx.playing.log, contains('seek 30'));
      await ctx.finish();
    });

    testWidgets('go back to the line being sung when nobody chooses', (tester) async {
      final ctx = await _listen(tester, answers: _lyrics);
      await ctx.playUntil(const Duration(seconds: 11));
      await ctx.press([up, up, down, down]);
      await ctx.settle(lyricsReturnDelay);

      await ctx.press([down, select]);

      expect(ctx.playing.log, contains('seek 20'));
      await ctx.finish();
    });

    testWidgets('are measured in the size they are drawn in', (tester) async {
      final ctx = await _listen(tester, answers: _lyrics, window: const Size(900, 700));

      final words = find.descendant(of: find.byType(LyricsPanel), matching: find.byType(RichText));
      for (final verse in tester.renderObjectList<RenderParagraph>(words)) {
        expect(verse.size.height, moreOrLessEquals(verse.textSize.height));
      }
      expect(words, findsWidgets);
      await ctx.finish();
    });

    group('with a mouse', () {
      /// Sixty lines, one every three seconds.
      final many = {
        ..._lyrics,
        'GET /Audio/s1/Lyrics': {
          'Lyrics': [
            for (var i = 1; i <= 60; i++) {'Text': 'Verse $i', 'Start': Duration(seconds: 3 * i).inTicks},
          ],
        },
      };

      List<int> seen(WidgetTester tester) => [
        for (final text in tester.widgetList<Text>(
          find.descendant(of: find.byType(LyricsPanel), matching: find.textContaining('Verse')).hitTestable(),
        ))
          int.parse(text.textSpan!.toPlainText().split(' ').last),
      ];

      Future<(TestContext, TestMouse)> open(WidgetTester tester) async {
        final ctx = await _listen(tester, answers: many, window: const Size(1280, 800));
        await ctx.playUntil(const Duration(seconds: 4));
        final mouse = TestMouse(ctx);
        await mouse.pointAt(find.byType(LyricsPanel));
        return (ctx, mouse);
      }

      testWidgets('are read ahead with the wheel, and follow the song again later', (tester) async {
        final (ctx, mouse) = await open(tester);
        final before = seen(tester);
        expect(before, contains(1));

        await mouse.scroll(900);
        final ahead = seen(tester);
        expect(ahead, hasLength(greaterThanOrEqualTo(before.length)));
        expect(ahead, isNot(contains(before.last)));
        await ctx.playUntil(const Duration(seconds: 7));
        expect(seen(tester), ahead);
        await ctx.settle(lyricsReturnDelay);

        expect(seen(tester), contains(2));
        await ctx.finish();
      });

      testWidgets('are sung from the line that is clicked', (tester) async {
        final (ctx, mouse) = await open(tester);
        await mouse.scroll(900);
        final verse = seen(tester)[2];

        await mouse.click(find.text('Verse $verse'));

        expect(ctx.playing.log, contains('seek ${3 * verse}'));
        await ctx.playUntil(Duration(seconds: 3 * verse));
        expect(seen(tester), contains(verse));
        await ctx.finish();
      });

      testWidgets('go on from what is on the screen with the arrows', (tester) async {
        final (ctx, mouse) = await open(tester);
        await ctx.press([up, up]);
        await mouse.scroll(900);
        final ahead = seen(tester);
        expect(ahead.first, greaterThan(9));

        await ctx.press([down, select]);

        final sung = int.parse(ctx.playing.log.lastWhere((entry) => entry.startsWith('seek')).split(' ').last) ~/ 3;
        expect(sung, inInclusiveRange(ahead.first, ahead.last));
        await ctx.finish();
      });

      testWidgets('without times stay where they are when they are clicked', (tester) async {
        final ctx = await _listen(tester, songs: 2, start: 1, answers: _lyrics, window: const Size(1280, 800));
        final mouse = TestMouse(ctx);
        await mouse.pointAt(find.byType(LyricsPanel));
        await mouse.scroll(300);
        expect(find.text('Line 1 without a time').hitTestable(), findsNothing);
        final line = find.textContaining('without a time').hitTestable().first;
        final place = tester.getTopLeft(line);

        await mouse.click(line);

        expect(tester.getTopLeft(find.textContaining('without a time').hitTestable().first), place);
        expect(mouse.cursor, SystemMouseCursors.basic);
        await ctx.finish();
      });
    });

    testWidgets('without times are read with the arrow keys', (tester) async {
      final ctx = await _listen(tester, songs: 2, start: 1, answers: _lyrics);
      expect(find.text('Line 1 without a time'), findsOneWidget);

      await ctx.press([up, up, down, down]);

      expect(find.text('Line 1 without a time'), findsNothing);
      await ctx.finish();
    });

    testWidgets('without times stay at the line at the top when the level changes', (tester) async {
      final ctx = await _listen(
        tester,
        songs: 2,
        start: 1,
        answers: {
          ..._lyrics,
          'GET /Audio/s2/Lyrics': {
            'Lyrics': [
              for (var i = 1; i <= 40; i++) {'Text': 'Line $i ${'goes on and on ' * (i % 5)}'},
            ],
          },
        },
      );
      await ctx.press([up, up, down, down, down]);
      final lines = find.descendant(of: find.byType(LyricsPanel), matching: find.byType(Text));
      String line() => tester.widget<Text>(lines.first).textSpan!.toPlainText();
      final before = line();
      expect(before, isNot(startsWith('Line 1 ')));

      for (final zoom in [125, 80, 100]) {
        ctx.session.preferences.zoom.value = zoom;
        await ctx.settle();

        expect(line(), before, reason: '$zoom %');
        expect(tester.getRect(lines.first).top, greaterThanOrEqualTo(tester.getRect(find.byType(LyricsPanel)).top));
      }
      await ctx.finish();
    });

    testWidgets('without times stay there also when all of them fitted for a while', (tester) async {
      final ctx = await _listen(
        tester,
        songs: 2,
        start: 1,
        window: const Size(1920, 1080),
        answers: {
          ..._lyrics,
          'GET /Audio/s2/Lyrics': {
            'Lyrics': [
              for (var i = 1; i <= 25; i++) {'Text': 'Line $i'},
            ],
          },
        },
      );
      final zoom = ctx.services.preferences.zoom..value = 150;
      await ctx.press([up, up, down, down]);
      final lines = find.descendant(of: find.byType(LyricsPanel), matching: find.byType(Text));
      String line() => tester.widget<Text>(lines.first).textSpan!.toPlainText();
      final before = line();
      expect(before, isNot('Line 1'));

      zoom.value = 60;
      await ctx.settle();
      expect(lines, findsNWidgets(25));
      zoom.value = 150;
      await ctx.settle();
      expect(line(), before);

      // Words that all fit had left the remote to the buttons.
      await ctx.press([up, up, up]);
      final next = line();
      expect(next, isNot(before));
      zoom.value = 175;
      await ctx.settle();
      expect(line(), next);
      await ctx.finish();
    });

    testWidgets('that fit on the screen do not take the remote', (tester) async {
      final ctx = await _listen(
        tester,
        songs: 2,
        start: 1,
        answers: {
          ..._lyrics,
          'GET /Audio/s2/Lyrics': const {
            'Lyrics': [
              {'Text': 'One line is all'},
            ],
          },
        },
      );

      await ctx.press([up, up, down]);

      expect(_button(tester), 'Pause');
      await ctx.finish();
    });

    testWidgets('give the remote back when the next song has none', (tester) async {
      final ctx = await _listen(tester, start: 1, answers: _lyrics);
      await ctx.press([up, up]);
      expect(_button(tester), isNull);

      await ctx.finishSong();

      expect(find.byType(LyricsPanel), findsNothing);
      expect(_button(tester), 'Pause');
      await ctx.finish();
    });

    testWidgets('can be put away, also for the next time', (tester) async {
      final ctx = await _listen(tester, answers: _lyrics);

      await _use(ctx, _toLyrics);

      expect(find.byType(LyricsPanel), findsNothing);
      expect(ctx.session.preferences.isShowingLyrics.value, isFalse);
      await ctx.finish();
    });
  });

  group('queue', () {
    testWidgets('plays the song that is selected', (tester) async {
      final ctx = await _listen(tester);
      await _use(ctx, _toQueue);
      expect(find.byType(QueuePanel), findsOneWidget);

      await ctx.press([up, up, down, down, select]);

      expect(ctx.session.music.song.value?.id, 's3');
      await ctx.finish();
    });

    testWidgets('moves a song, and puts it back with Back', (tester) async {
      final ctx = await _listen(tester, songs: 4);
      await _use(ctx, _toQueue);
      await ctx.press([up, up, down]);
      await ctx.hold(select);
      await ctx.choose('Move');
      await ctx.press([down, down]);
      await ctx.shoot('music-queue-moving');
      expect(_queue(ctx), ['Song 1', 'Song 3', 'Song 4', 'Song 2']);
      expect(focusedSong(tester), 'Song 2');

      await ctx.back();
      expect(_queue(ctx), ['Song 1', 'Song 2', 'Song 3', 'Song 4']);
      expect(find.byType(QueuePanel), findsOneWidget);
      await ctx.hold(select);
      await ctx.choose('Move');
      await ctx.press([down, select]);

      expect(_queue(ctx), ['Song 1', 'Song 3', 'Song 2', 'Song 4']);
      expect(ctx.session.music.song.value?.id, 's1');
      await ctx.finish();
    });

    testWidgets('carries a song far with the channel keys', (tester) async {
      final ctx = await _listen(tester, songs: 20);
      await _use(ctx, _toQueue);
      await ctx.press([up, up, down]);
      await ctx.hold(select);
      await ctx.choose('Move');

      await ctx.press([LogicalKeyboardKey.channelDown, down]);

      expect(focusedSong(tester), 'Song 2');
      expect(_queue(ctx).indexOf('Song 2'), greaterThan(5));
      await ctx.press([LogicalKeyboardKey.channelUp, LogicalKeyboardKey.channelUp]);
      expect(_queue(ctx).first, 'Song 2');
      await ctx.finish();
    });

    testWidgets('shows a favourite at once, and lets it be taken back', (tester) async {
      final ctx = await _listen(
        tester,
        answers: const {
          'POST /UserFavoriteItems/s2': <String, Object?>{},
          'DELETE /UserFavoriteItems/s2': <String, Object?>{},
        },
      );
      await _use(ctx, _toQueue);
      await ctx.press([up, up, down]);
      await ctx.hold(select);

      await ctx.choose('Add to favourites');
      expect([for (final row in songRows(tester)) row.song!.isFavorite], [false, true, false]);
      expect(focusedSong(tester), 'Song 2');
      await ctx.hold(select);
      await ctx.choose('Remove from favourites');

      expect(ctx.server.changes, ['POST /UserFavoriteItems/s2', 'DELETE /UserFavoriteItems/s2']);
      expect([for (final row in songRows(tester)) row.song!.isFavorite], [false, false, false]);
      await ctx.finish();
    });

    testWidgets('takes a song out, and stays where it was', (tester) async {
      final ctx = await _listen(tester, songs: 4);
      await _use(ctx, _toQueue);
      await ctx.press([up, up, down, down]);
      await ctx.hold(select);

      await ctx.choose('Take out of the queue');

      expect(_queue(ctx), ['Song 1', 'Song 2', 'Song 4']);
      expect(focusedSong(tester), 'Song 4');
      await ctx.finish();
    });

    testWidgets('has thousands of songs without building them all', (tester) async {
      final ctx = await _listen(tester, songs: 2000);
      await _use(ctx, _toQueue);

      expect(find.text('1 of 2000'), findsOneWidget);
      expect(songRows(tester), hasLength(lessThan(30)));
      await ctx.finish();
    });

    testWidgets('can be saved as a playlist, also when it ends meanwhile', (tester) async {
      final ctx = await _listen(
        tester,
        songs: 2,
        start: 1,
        answers: const {
          'POST /Playlists': {'Id': 'new'},
        },
      );
      await _use(ctx, _toMore);
      await ctx.choose('Save the queue as a playlist');
      await ctx.finishSong();
      expect(ctx.session.music.song.value, isNull);

      await ctx.enter('monday');

      final body = ctx.server.requests.singleWhere((request) => request.uri.path == '/Playlists').body;
      expect(body, containsPair('Name', 'monday'));
      expect(body, containsPair('Ids', ['s1', 's2']));
      await ctx.finish();
    });
  });

  group('the sign', () {
    testWidgets('is reached with Up, opens the screen, and gives the remote back', (tester) async {
      final ctx = await _listen(tester);
      await ctx.back();
      expect(find.byType(NowPlayingScreen), findsNothing);
      expect(find.text('Song 1'), findsOneWidget);

      await ctx.press([up, up, select]);

      expect(find.byType(NowPlayingScreen), findsOneWidget);
      await ctx.back();
      await ctx.back();
      await ctx.press([down]);
      expect(tester.widgetList<ItemCard>(find.byType(ItemCard)).any((card) => card.isFocused), isTrue);
      await ctx.finish();
    });

    /// Leaves the remote on the sign, over a page whose error has gone since.
    Future<TestContext> waitOnSign(WidgetTester tester) async {
      final ctx = await _listen(tester, answers: const {'GET /Items/al2': ServerUnreachable('')});
      await ctx.back();
      openItem(tester.element(find.byType(HomeShell)), BaseItemDto(newAlbum(2)));
      await ctx.settle();
      expect(find.text(t('error_server_unreachable')), findsOneWidget);
      await ctx.press([up]);
      ctx.server.answers['GET /Items/al2'] = newAlbum(2);
      await ctx.settle(retryDelay * 2);
      expect(find.byType(ErrorPanel), findsNothing);
      return ctx;
    }

    bool isOnPage() => primaryFocus!.context!.findAncestorWidgetOfExactType<ButtonRow>() != null;

    testWidgets('gives the remote to the page when what had it is gone', (tester) async {
      final ctx = await waitOnSign(tester);

      await ctx.press([down]);

      expect(isOnPage(), isTrue);
      await ctx.finish();
    });

    testWidgets('gives the remote to the page when the music ends', (tester) async {
      final ctx = await waitOnSign(tester);

      await ctx.session.player.stop();
      await ctx.settle();

      expect(isOnPage(), isTrue);
      await ctx.finish();
    });

    testWidgets('comes after the last tab, not after the picture of the person', (tester) async {
      final ctx = await _listen(tester);
      await ctx.back();
      final buttons = tester.widget<ButtonRow>(find.byType(ButtonRow).first).actions.length;
      List<LogicalKeyboardKey> all(LogicalKeyboardKey key) => [for (var i = 0; i < buttons; i++) key];

      await ctx.press([up, ...all(right), select]);
      expect(find.byType(NowPlayingScreen), findsOneWidget);
      await ctx.back();
      await ctx.press([left]);
      expect(find.byType(SettingsView), findsOneWidget);

      await ctx.press([...all(left), right]);

      expect(find.byType(SearchView), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('stays away from the player for films, and goes when the music does', (tester) async {
      final ctx = await _listen(tester);
      await ctx.back();

      ctx.server.answers['POST /Items/m1/PlaybackInfo'] = {
        'PlaySessionId': 'p',
        'MediaSources': newFilm(1)['MediaSources'],
      };
      await ctx.play(newFilm(1));

      expect(find.text('Song 1'), findsNothing);
      expect(ctx.session.music.song.value, isNull);
      await ctx.finish();
    });
  });

  testWidgets('the sign is reached from the top of a long text', (tester) async {
    final ctx = await _listen(tester);
    await ctx.back();
    openReadingPage(tester.element(find.byType(HomeShell)), title: 'Story', children: const [SizedBox(height: 5000)]);
    await ctx.settle();

    await ctx.press([down, up, select]);
    expect(find.byType(NowPlayingScreen), findsNothing);
    await ctx.press([up, select]);

    expect(find.byType(NowPlayingScreen), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('the sign has the way to other people beside it', (tester) async {
    final ctx = await _listen(tester);
    await ctx.back();
    openReadingPage(tester.element(find.byType(HomeShell)), title: 'Story', children: const [SizedBox(height: 90)]);
    await ctx.settle();

    await ctx.press([up, right, select]);
    expect(find.text('Manage people'), findsOneWidget);
    await ctx.back();
    await ctx.press([left, select]);

    expect(find.byType(NowPlayingScreen), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('music that ends leaves the remote on the person', (tester) async {
    final ctx = await _listen(tester);
    await ctx.back();
    openReadingPage(tester.element(find.byType(HomeShell)), title: 'Story', children: const [SizedBox(height: 90)]);
    await ctx.settle();
    await ctx.press([up, right]);

    await ctx.press([LogicalKeyboardKey.mediaStop]);
    await ctx.press([select]);

    expect(find.text('Manage people'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('a failure behind another screen shows in the sign, and is told once', (tester) async {
    final ctx = await _listen(tester, songs: 2, answers: const {'POST /Items/s2/PlaybackInfo': 500});
    await ctx.back();
    Finder sign(IconData icon) => find.descendant(of: find.byType(ScreenCorner), matching: find.byIcon(icon));
    expect(sign(AppIcons.playing), findsOneWidget);
    final reason = find.text(t('music_error_unplayable'));

    await ctx.press([nextKey]);

    expect(sign(AppIcons.playing), findsNothing);
    expect(sign(AppIcons.error), findsOneWidget);
    expect(reason, findsOneWidget);
    await ctx.settle(noticeDuration);
    expect(reason, findsNothing);
    await ctx.finish();
  });

  testWidgets('a failure on the screen for music is not told twice', (tester) async {
    final ctx = await _listen(tester, songs: 2, answers: const {'GET /Items/s2': ServerUnreachable('')});

    await ctx.press([nextKey]);

    expect(find.text(t('error_server_unreachable')), findsOneWidget);
    await ctx.finish();
  });

  group('keys for music', () {
    testWidgets('work wherever someone is', (tester) async {
      final ctx = await _listen(tester);
      await ctx.back();

      await ctx.press([playKey]);
      expect(ctx.playing.log.last, 'pause');
      await ctx.press([playKey]);
      expect(ctx.playing.log.last, 'play');
      await ctx.press([nextKey]);
      expect(ctx.session.music.song.value?.id, 's2');
      await ctx.press([previousKey]);
      expect(ctx.session.music.song.value?.id, 's1');
      await ctx.press([LogicalKeyboardKey.mediaStop]);
      expect(ctx.session.music.song.value, isNull);
      await ctx.finish();
    });
  });

  testWidgets('a song that is over makes no list load again', (tester) async {
    final ctx = await _listen(tester);
    ctx.server.requests.clear();

    await ctx.press([nextKey]);
    await ctx.settle(const Duration(seconds: 4));

    expect(ctx.server.to('/Sessions/Playing/Stopped'), hasLength(1));
    expect(ctx.server.to('/UserItems/Resume'), isEmpty);
    expect(ctx.server.to('/Items/Latest'), isEmpty);
    await ctx.finish();
  });

  testWidgets('the key for play leaves a song on that is still opening, and tries a failed one again', (tester) async {
    final ctx = await _listen(tester);
    final answer = ctx.server.answers['POST /Items/s2/PlaybackInfo'];
    final opening = ctx.server.answers['POST /Items/s2/PlaybackInfo'] = Completer<Object?>();
    PlaybackPhase phase() => ctx.session.player.playback.state.value.phase;

    await ctx.press([nextKey, LogicalKeyboardKey.mediaPlay]);
    expect(phase(), PlaybackPhase.loading);
    opening.complete(answer);
    await ctx.settle();
    expect(phase(), PlaybackPhase.playing);

    ctx.server.answers['GET /Items/s3'] = const ServerUnreachable('');
    await ctx.press([nextKey]);
    expect(ctx.session.music.hasFailed, isTrue);
    ctx.server.answers['GET /Items/s3'] = newSong(3);
    await ctx.press([LogicalKeyboardKey.mediaPlay]);

    expect(phase(), PlaybackPhase.playing);
    await ctx.finish();
  });

  testWidgets('the keys for skipping go as far as the person has set', (tester) async {
    final ctx = await _listen(
      tester,
      answers: {
        'GET /DisplayPreferences/usersettings': {
          'CustomPrefs': {'skipForwardLength': '45000', 'skipBackLength': '20000'},
        },
      },
    );
    await ctx.playUntil(const Duration(seconds: 30));

    await ctx.press([LogicalKeyboardKey.mediaFastForward]);
    expect(ctx.playing.log.last, 'seek 75');
    await ctx.press([LogicalKeyboardKey.mediaRewind]);

    expect(ctx.playing.log.last, 'seek 55');
    await ctx.finish();
  });

  for (final (key, place) in [
    (LogicalKeyboardKey.mediaFastForward, 'seek 60'),
    (LogicalKeyboardKey.mediaRewind, 'seek 20'),
    (LogicalKeyboardKey.mediaSkipForward, 'seek 60'),
    (LogicalKeyboardKey.mediaSkipBackward, 'seek 20'),
  ]) {
    testWidgets('${key.debugName} also skips when it ends the screensaver', (tester) async {
      final ctx = await _listen(tester);
      await ctx.playUntil(const Duration(seconds: 30));
      ctx.services.idle.rest();
      await ctx.settle();
      expect(find.byType(Screensaver), findsOneWidget);

      // Flutter's test tools know no place on a keyboard for some of them.
      await tester.sendKeyEvent(key, physicalKey: PhysicalKeyboardKey.f24);
      await ctx.settle();

      expect(find.byType(Screensaver), findsNothing);
      expect(ctx.playing.log.last, place);
      await ctx.finish();
    });
  }

  group('songs on their way', () {
    Future<(TestContext, Completer<Object?>)> ask(WidgetTester tester) async {
      final ctx = TestContext(tester, MusicServer().all());
      await ctx.start();
      final songs = ctx.server.answers['GET /Items'] = Completer<Object?>();
      unawaited(ctx.session.music.play(BaseItemDto(newAlbum(1))));
      await ctx.settle();
      expect(find.text(t('music_loading')), findsOneWidget);
      return (ctx, songs);
    }

    testWidgets('stay away once someone else is there', (tester) async {
      final (ctx, songs) = await ask(tester);
      final session = ctx.session;

      await ctx.services.accounts.activate(null);
      await ctx.settle();
      songs.complete(newPage([newSong(1)]));
      // As does a channel that had to be looked up first.
      unawaited(session.player.play(BaseItemDto(newFilm(1))));
      await ctx.settle();

      expect(ctx.platform.player.sessions, isEmpty);
      await ctx.finish();
    });

    testWidgets('give way to a playlist that was chosen after them', (tester) async {
      final (ctx, songs) = await ask(tester);
      final films = ctx.server.answers['GET /Playlists/list/Items'] = Completer<Object?>();

      unawaited(
        playItem(tester.element(find.byType(ItemCard).first), const BaseItemDto({'Id': 'list', 'Type': 'Playlist'})),
      );
      songs.complete(newPage([newSong(1)]));
      await ctx.settle();
      expect(ctx.platform.player.sessions, isEmpty);
      films.complete(newPage([newFilm(1)]));
      await ctx.settle();

      expect(ctx.session.player.state.value.item?.id, 'm1');
      await ctx.finish();
    });

    testWidgets('are called off with Stop', (tester) async {
      final (ctx, songs) = await ask(tester);

      await ctx.press([LogicalKeyboardKey.mediaStop]);
      expect(find.text(t('music_loading')), findsNothing);
      songs.complete(newPage([newSong(1)]));
      await ctx.settle();

      expect(ctx.platform.player.sessions, isEmpty);
      await ctx.finish();
    });
  });

  testWidgets('leaves time for the lyrics before the screensaver comes', (tester) async {
    final ctx = await _listen(tester, answers: _lyrics);
    ctx.services.preferences.screensaverMinutes.value = 1;
    await ctx.settle(musicRestDelay - const Duration(minutes: 1));
    expect(find.byType(MusicRest), findsNothing);

    // The next song has lyrics as well.
    await ctx.session.player.next();
    await ctx.settle(const Duration(minutes: 1, seconds: 1));
    expect(find.byType(MusicRest), findsOneWidget);
    await ctx.session.player.previous();
    await ctx.settle();

    expect(ctx.session.music.lyrics.value, isNotNull);
    expect(find.byType(MusicRest), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('leaves no time for lyrics that are behind another page', (tester) async {
    final ctx = await _listen(tester, answers: _lyrics);
    ctx.services.preferences.screensaverMinutes.value = 1;
    openMusicSettings(tester.element(find.byType(NowPlayingScreen)));
    await ctx.press([down]);

    await ctx.settle(const Duration(minutes: 1, seconds: 1));
    expect(find.byType(MusicRest), findsOneWidget);

    await ctx.press([down]);
    await ctx.back();
    await ctx.settle(musicRestDelay - const Duration(minutes: 1));
    expect(find.byType(MusicRest), findsNothing);
    await ctx.settle(const Duration(minutes: 1, seconds: 1));
    expect(find.byType(MusicRest), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('rests small on black when left alone, with the line being sung', (tester) async {
    final ctx = await _listen(tester, answers: _lyrics);
    await ctx.settle(musicRestDelay + const Duration(minutes: 1));
    expect(find.byType(MusicRest), findsOneWidget);
    final first = tester.getTopLeft(find.descendant(of: find.byType(MusicRest), matching: find.text('Song 1')).last);

    await ctx.settle(restStep * 2);
    await ctx.settle();

    final second = tester.getTopLeft(find.descendant(of: find.byType(MusicRest), matching: find.text('Song 1')).last);
    expect(second, isNot(first));
    await ctx.press([down]);
    expect(find.byType(MusicRest), findsNothing);
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('a quality to choose is only for those whose music may be converted', (tester) async {
    for (final canConvert in [true, false]) {
      final ctx = await _listen(
        tester,
        answers: {
          'GET /Users/Me': {
            'Id': 'u1',
            'Policy': {'EnableAudioPlaybackTranscoding': canConvert, 'EnableMediaPlayback': true},
          },
        },
      );
      await _use(ctx, _toMore);
      await ctx.choose('Sound and lyrics');

      expect(find.text('Quality of music'), canConvert ? findsOneWidget : findsNothing);
      expect(find.text('Quality on mobile data'), findsNothing);
      await ctx.finish();
    }
  });

  testWidgets('music on mobile data has a quality of its own', (tester) async {
    final ctx = await _listen(tester, prepare: (platform) => platform.network = FakeNetwork());
    await _use(ctx, _toMore);
    await ctx.choose('Sound and lyrics');

    await ctx.choose('Quality on mobile data');
    await ctx.shoot('music-quality-mobile-data');
    expect(find.text('144 MB an hour'), findsOneWidget);
    await ctx.choose('Up to 320 kbps');

    final DevicePreferences(:musicQuality, :musicQualityCostly) = ctx.services.preferences;
    expect(musicQualityCostly.value, const Quality.upTo(320000));
    expect(musicQuality.value, Quality.best);
    await ctx.finish();
  });
}

double _strength(WidgetTester tester, String verse) {
  final text = tester.widget<Text>(
    find.byWidgetPredicate((widget) => widget is Text && widget.textSpan?.toPlainText() == verse),
  );
  return text.style!.color!.a;
}

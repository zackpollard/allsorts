import 'dart:async';

import 'package:client/components/button_row.dart';
import 'package:client/components/pressable.dart';
import 'package:client/components/way_back.dart';
import 'package:client/constants.dart';
import 'package:client/i18n.dart';
import 'package:client/icons.dart';
import 'package:client/scope.dart';
import 'package:client/screens/live_tv/programme_rows.dart';
import 'package:client/screens/player/live_graphs.dart';
import 'package:client/screens/player/playback_info.dart';
import 'package:client/screens/settings/settings_view.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'live_tv_server.dart';
import 'test_mouse.dart';

/// The smallest that the window gets, and two that people have beside other windows.
const _windows = [Size(640, 360), Size(853, 480), Size(900, 600)];

void main() {
  Rect rectOf(WidgetTester tester, IconData icon) =>
      tester.getRect(find.ancestor(of: find.byIcon(icon), matching: find.byType(Pressable)).first);

  group('the buttons over a video', () {
    /// In order. The first three have a name, and so has the last one.
    const icons = [
      AppIcons.audio,
      AppIcons.subtitles,
      AppIcons.chapters,
      AppIcons.previous,
      AppIcons.next,
      AppIcons.favoriteBorder,
      AppIcons.more,
      AppIcons.volume,
      AppIcons.fullScreen,
    ];

    /// The second of three episodes, with everything to choose that there can be.
    Future<TestContext> play(WidgetTester tester, {Size? window}) async {
      final film = newFilm(2);
      final source = (film['MediaSources']! as List).cast<Map<String, Object?>>().single;
      final streams = [
        ...source['MediaStreams']! as List,
        {'Type': 'Subtitle', 'Index': 3, 'Codec': 'srt', 'DisplayTitle': 'English', 'IsTextSubtitleStream': true},
      ];
      final episode = {
        ...film,
        'Type': 'Episode',
        'Chapters': [
          for (var i = 0; i < 3; i++) {'Name': 'Part $i', 'StartPositionTicks': Duration(minutes: 30 * i).inTicks},
        ],
        'MediaSources': [
          {...source, 'MediaStreams': streams},
        ],
      };
      final ctx = TestContext(tester, {
        'GET /Items/m2': episode,
        'POST /Items/m2/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': episode['MediaSources']},
      });
      await ctx.start(window: window);
      unawaited(
        ctx.session.player.playAll([
          for (final item in [
            newFilm(1),
            episode,
            newFilm(3, extra: const {'Type': 'Episode'}),
          ])
            BaseItemDto(item),
        ], start: 1),
      );
      await ctx.settle();
      return ctx;
    }

    for (final window in _windows) {
      testWidgets('are all there and apart in ${window.width.round()} × ${window.height.round()}', (tester) async {
        final ctx = await play(tester, window: window);

        final places = [for (final icon in icons) rectOf(tester, icon)];
        expect(places.first.left, greaterThan(0));
        for (final (index, place) in places.skip(1).indexed) {
          expect(place.left, greaterThan(places[index].right), reason: '${icons[index + 1]} lies over ${icons[index]}');
        }
        expect(places.last.right, lessThan(window.width));
        // The first ones keep their name, where there is any room for that.
        expect(find.text('Audio'), window.width < 700 ? findsNothing : findsOneWidget);
        expect(find.text('More'), findsNothing);
        await ctx.finish();
      });
    }

    testWidgets('have their names back in a window that is made wider', (tester) async {
      final ctx = await play(tester, window: _windows[1]);

      tester.view.physicalSize = const Size(1280, 720);
      await ctx.settle();

      expect(find.text('Next episode'), findsOneWidget);
      expect(find.text('More'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('keep their names on a TV, where the remote brings the others', (tester) async {
      final ctx = await play(tester);
      ctx.services.zoomOf(ctx.session).value = DisplayZoom.levels.lastWhere((level) => level <= 125);
      await ctx.settle();

      expect(find.text('Next episode'), findsOneWidget);
      expect(find.text('More'), findsOneWidget);
      await ctx.finish();
    });
  });

  testWidgets('buttons leave their names out as soon as large texts have no room', (tester) async {
    const names = ['Night', 'River', 'Stone'];
    final ctx = TestContext(tester, const {});
    await ctx.start(window: const Size(1280, 800));
    Future<List<bool>> show(double textScale) async {
      await tester.pumpWidget(
        ServicesScope(
          services: ctx.services,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 520,
                  child: ButtonRow(
                    actions: [for (final name in names) RowAction(label: name, icon: AppIcons.play, onSelect: () {})],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.getRect(find.byIcon(AppIcons.play).last).right, lessThan(520));
      return [for (final name in names) find.text(name).evaluate().isNotEmpty];
    }

    expect(await show(1), [true, true, true]);
    expect(await show(1.3), [true, true, false]);
    await ctx.finish();
  });

  group('a row of names that is too long', () {
    final before = find.byIcon(AppIcons.arrowLeft);
    final after = find.byIcon(AppIcons.arrowRight);

    Map<String, Object?> newNames(int count) => {
      'GET /UserViews': newPage([
        for (var i = 0; i < count; i++)
          {'Id': 'l$i', 'Name': 'MMMMMMMM$i', 'Type': 'CollectionFolder', 'CollectionType': 'movies'},
      ]),
    };

    testWidgets('has arrows that stay, and every page can be clicked', (tester) async {
      final ctx = TestContext(tester, newNames(12));
      await ctx.start(window: _windows.last);
      final mouse = TestMouse(ctx);
      expect(before, findsNothing);
      expect(after, findsOneWidget);
      expect(find.byIcon(AppIcons.settings).hitTestable(), findsNothing);

      while (after.evaluate().isNotEmpty) {
        await mouse.click(after);
      }
      await mouse.click(find.byIcon(AppIcons.settings));

      expect(find.byType(SettingsView), findsOneWidget);
      await mouse.moveTo(const Offset(450, 500));
      expect(before, findsOneWidget);
      await ctx.finish();
    });

    testWidgets('cuts through none of them', (tester) async {
      final ctx = TestContext(tester, newNames(12));
      await ctx.start(window: _windows.last);
      final arrow = tester.getRect(find.ancestor(of: after, matching: find.byType(GestureDetector)).first);
      Future<double> lightIn(Rect area) async => (await ctx.brightestIn(area)).computeLuminance();

      final row = tester.getRect(find.byIcon(AppIcons.search));
      expect(await lightIn(Rect.fromLTRB(arrow.left - 80, row.top, arrow.left - 25, row.bottom)), greaterThan(0.2));
      expect(await lightIn(Rect.fromLTRB(arrow.left - 4, row.top, arrow.left, row.bottom)), lessThan(0.05));
      await ctx.finish();
    });

    testWidgets('has none where everything fits', (tester) async {
      final ctx = TestContext(tester, newNames(2));
      await ctx.start(window: _windows.last);

      expect(before, findsNothing);
      expect(after, findsNothing);
      await ctx.finish();
    });

    testWidgets('has none on a TV', (tester) async {
      final ctx = TestContext(tester, newNames(30));
      await ctx.start();

      expect(after, findsNothing);
      await ctx.finish();
    });
  });

  for (final window in _windows.take(2)) {
    final hasRoom = window != _windows.first;
    testWidgets('what is played ${hasRoom ? 'stands clear of' : 'waits for'} the controls over a channel at $window', (
      tester,
    ) async {
      // As much as there can be to say.
      const source = {
        'Id': 'source1',
        'LiveStreamId': 'tuner1',
        'IsInfiniteStream': true,
        'TranscodingUrl': '/videos/c1/master.m3u8',
        'Container': 'ts',
        'Bitrate': 30384000,
        'MediaStreams': [
          {'Type': 'Video', 'Index': 0, 'Codec': 'hevc', 'Width': 3840, 'Height': 2160, 'VideoRangeType': 'HLG'},
          {'Type': 'Audio', 'Index': 1, 'Codec': 'ac3', 'ChannelLayout': '5.1', 'SampleRate': 48000, 'BitRate': 384000},
        ],
      };
      final server = LiveTvServer(
        tester,
        answers: const {
          'POST /Items/c1/PlaybackInfo': {
            'PlaySessionId': 'p',
            'MediaSources': [source],
          },
          'GET /Sessions': [
            {
              'DeviceId': 'test',
              'TranscodingInfo': {
                'IsVideoDirect': false,
                'IsAudioDirect': false,
                'VideoCodec': 'h264',
                'AudioCodec': 'aac',
                'Width': 1920,
                'Height': 1080,
                'Bitrate': 8000000,
                'TranscodeReasons': ['VideoRangeTypeNotSupported', 'AudioChannelsNotSupported', 'DirectPlayError'],
              },
            },
          ],
        },
      );
      final ctx = server.context..platform.relay = FakeRelay();
      await server.open(window: window);
      final mouse = TestMouse(ctx);
      await ctx.press([select]);
      await mouse.pointAt(find.byIcon(AppIcons.more));
      await mouse.press();
      await ctx.choose('Playback information');
      ctx.platform.player.sessions.last
        ..shown = (range: VideoRangeType.sdr, isConverted: true)
        ..work = (decoder: PictureDecoder.graphicsChip, name: 'vaapi', dropped: 3, screenRate: 60, tries: 1)
        ..arrival = const Arrival(received: 1000000, buffered: Duration(seconds: 8));
      await ctx.settle(infoRefresh);
      await mouse.moveTo(const Offset(400, 300));

      Rect boxOf(Finder what) => tester.getRect(what);
      final box = find.descendant(of: find.byType(PlaybackInfo), matching: find.byType(DecoratedBox));
      if (hasRoom) {
        expect(boxOf(box.first).overlaps(boxOf(find.byType(BackArrow))), isFalse);
        expect(boxOf(box.first).bottom, lessThan(boxOf(find.text('1   Channel 1')).top));
      } else {
        expect(box, findsNothing);
      }

      await ctx.settle(const Duration(seconds: 10));
      expect(find.byType(BackArrow), findsNothing);
      expect(find.descendant(of: find.byType(PlaybackInfo), matching: find.byType(LiveGraph)), findsNWidgets(3));
      expect(Rect.fromLTWH(0, 0, window.width, window.height).expandToInclude(boxOf(box.first)).size, window);
      final word = find.descendant(of: box, matching: find.byType(Text)).first;
      expect(boxOf(word).height, greaterThan(9), reason: 'Smaller than this, nobody can read it');
      await ctx.finish();
    });
  }

  testWidgets('the list of channels says how long a programme goes on, above the next one', (tester) async {
    final server = LiveTvServer(tester);
    final ctx = await server.open(tab: LiveTvTab.channels, window: _windows.first);

    final left = tester.getRect(find.text(t('time_left', {'time': '49m'})).first);
    expect(left.left, greaterThan(tester.getRect(find.text('Channel 1')).right));
    expect(left.right, lessThan(_windows.first.width));
    expect(left.bottom, lessThan(tester.getRect(find.textContaining('Show 1-1')).top));
    await ctx.finish();
  });

  group('beside what they belong to, programmes have room in the smallest window', () {
    void expectWhole(WidgetTester tester, String programme) {
      final rows = find.byType(ProgrammeRows);
      final area = tester.getRect(rows);
      expect(area.width, greaterThan(300));
      final texts = find.descendant(of: rows, matching: find.byType(Text));
      expect(find.descendant(of: rows, matching: find.text(programme)), findsOneWidget);
      expect(find.descendant(of: rows, matching: find.textContaining('Today')), findsOneWidget);
      for (var i = 0; i < texts.evaluate().length; i++) {
        expect(tester.getRect(texts.at(i)).right, lessThanOrEqualTo(area.right));
      }
    }

    testWidgets('on the page of a channel', (tester) async {
      final ctx = await LiveTvServer(tester).open(tab: LiveTvTab.channels, window: _windows.first);

      await ctx.hold(select);
      await ctx.choose(t('channel_programmes'));

      expectWhole(tester, 'Show 1-0');
      await ctx.finish();
    });

    testWidgets('on the page of a series', (tester) async {
      final server = LiveTvServer(tester);
      const rule = {'Id': 's1', 'Name': 'Night Boat', 'ChannelName': 'Channel 2'};
      server.context.server.answers.addAll({
        'GET /LiveTv/SeriesTimers': newPage([rule]),
        'GET /LiveTv/SeriesTimers/s1': rule,
        'GET $timersPath': newPage([
          newTimer(server, '2-2', extra: {'SeriesTimerId': 's1'}),
        ]),
      });
      final ctx = await server.open(tab: LiveTvTab.series, window: _windows.first);

      await ctx.press([select]);

      expectWhole(tester, 'Show 2-2');
      await ctx.finish();
    });
  });

  for (final (window, isClear) in [(_windows[1], true), (const Size(1280, 720), false)]) {
    testWidgets('a long subtitle ${isClear ? 'makes way for' : 'stays beside'} the button to skip at $window', (
      tester,
    ) async {
      const line = '- and a second speaker, who has quite a lot more to say than the first one had';
      final source = (newFilm(1)['MediaSources']! as List).cast<Map<String, Object?>>().single;
      final sources = [
        {...source, 'HasSegments': true},
      ];
      final film = newFilm(1, extra: {'MediaSources': sources});
      final ctx = TestContext(tester, {
        'GET /Items/m1': film,
        'POST /Items/m1/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': sources},
        'GET /MediaSegments/source1': newPage([
          {'Id': 'intro', 'Type': 'Intro', 'StartTicks': 0, 'EndTicks': const Duration(minutes: 1).inTicks},
        ]),
      });
      await ctx.start(window: window);
      await ctx.play(film);
      await ctx.settle(const Duration(seconds: 6));
      ctx.platform.player.sessions.last.position = const Duration(seconds: 10);
      await ctx.settle();
      ctx.session.player.playback.subtitle.value = SubtitleText(main: SubtitleWords.read(line));
      await tester.pump();

      final words = tester.getRect(find.text(line));
      final button = rectOf(tester, AppIcons.next);
      expect(words.bottom <= button.top, isClear);
      expect(words.overlaps(button), isFalse);
      await ctx.finish();
    });
  }
}

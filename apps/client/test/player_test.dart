import 'package:client/screens/music/song_list.dart';
import 'package:client/screens/player/playback_info.dart';
import 'package:client/screens/player_controls.dart';
import 'package:client/screens/player_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'music_server.dart';

const _length = Duration(minutes: 30);

Map<String, Object?> _newSubtitle(int index, String title, {bool isText = true}) => {
  'Type': 'Subtitle',
  'Index': index,
  'Codec': isText ? 'subrip' : 'PGSSUB',
  'DisplayTitle': title,
  'IsTextSubtitleStream': isText,
  'SupportsExternalStream': isText,
};

/// Thirty minutes long, with an intro after half a minute and credits for the last two minutes.
Map<String, Object?> _newEpisode(int number, {List<Map<String, Object?>> versions = const []}) => {
  'Id': 'e$number',
  'Name': 'Episode $number',
  'Type': 'Episode',
  'MediaType': 'Video',
  'SeriesId': 'series',
  'SeriesName': 'The Series',
  'IndexNumber': number,
  'ParentIndexNumber': 1,
  'RunTimeTicks': _length.inTicks,
  'Chapters': [
    {'Name': 'Opening', 'StartPositionTicks': 0},
    {'Name': 'The harbour', 'StartPositionTicks': const Duration(minutes: 10).inTicks},
  ],
  'MediaSources': [
    {
      'Id': 'e$number',
      'Name': 'Small',
      'Container': 'mkv',
      'Bitrate': 9000000,
      'RunTimeTicks': _length.inTicks,
      'SupportsDirectPlay': true,
      'SupportsTranscoding': true,
      'HasSegments': true,
      'DefaultAudioStreamIndex': 1,
      'MediaStreams': [
        {
          'Type': 'Video',
          'Index': 0,
          'Codec': 'h264',
          'BitRate': 8800000,
          'Width': 1920,
          'Height': 1080,
          'RealFrameRate': 23.976,
        },
        {'Type': 'Audio', 'Index': 1, 'Codec': 'aac', 'DisplayTitle': 'English'},
        {'Type': 'Audio', 'Index': 2, 'Codec': 'aac', 'DisplayTitle': 'French'},
        _newSubtitle(3, 'Danish'),
        _newSubtitle(4, 'German'),
      ],
    },
    ...versions,
  ],
};

Map<String, Object?> _newLines(String text) => {
  'TrackEvents': [
    {
      'StartPositionTicks': const Duration(seconds: 1).inTicks,
      'EndPositionTicks': const Duration(seconds: 20).inTicks,
      'Text': text,
    },
  ],
};

void main() {
  Future<TestContext> play(WidgetTester tester, {Map<String, Object?> answers = const {}, UserPolicy? policy}) async {
    final ctx = TestContext(tester, {
      for (final number in [1, 2]) ...{
        'GET /Items/e$number': _newEpisode(number),
        'POST /Items/e$number/PlaybackInfo': {
          'PlaySessionId': 'p',
          'MediaSources': _newEpisode(number)['MediaSources'],
        },
        'GET /Videos/e$number/e$number/Subtitles/3/0/Stream.js': _newLines('Goddag'),
        'GET /Videos/e$number/e$number/Subtitles/4/0/Stream.js': _newLines('Guten Tag'),
      },
      'GET /Shows/series/Episodes': newPage([_newEpisode(1), _newEpisode(2)]),
      'GET /MediaSegments/e1': newPage([
        _newSegment('Intro', from: const Duration(seconds: 30), to: const Duration(seconds: 90)),
        _newSegment('Outro', from: const Duration(minutes: 28), to: _length),
      ]),
      'GET /Users/Me': {
        'Id': 'u1',
        'Name': 'Zed',
        'Policy': (policy ?? UserPolicy.of(enableSubtitleManagement: true, enableVideoPlaybackTranscoding: true)).json,
        'Configuration': {'EnableNextEpisodeAutoPlay': true},
      },
      ...answers,
    });
    await ctx.start();
    await ctx.play(_newEpisode(1));
    expect(find.byType(PlayerScreen), findsOneWidget);
    return ctx;
  }

  Future<void> jump(TestContext ctx, Duration position) async {
    ctx.platform.player.sessions.last.position = position;
    await ctx.settle();
  }

  /// Opens one of the buttons below the timeline. They are in the order they have on screen.
  Future<void> open(TestContext ctx, int button) =>
      ctx.press([up, down, for (var i = 0; i < button; i++) right, select]);

  testWidgets('the channel keys show the name of the next chapter, and go there', (tester) async {
    final ctx = await play(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.channelUp);
    await tester.pump();
    expect(find.text('10:00   The harbour'), findsOneWidget);
    await ctx.settle();

    expect(ctx.platform.player.sessions.single.log.last, 'seek 600');
    await ctx.finish();
  });

  for (final (isAllowed, handling) in [(true, 'repackages it'), (false, 'leaves it as it is')]) {
    testWidgets('a transport stream in the middle: the server $handling for someone who may have videos converted: '
        '$isAllowed', (tester) async {
      final ctx = await play(tester, policy: UserPolicy.of(enableVideoPlaybackTranscoding: isAllowed));
      final version = (_newEpisode(2)['MediaSources']! as List).cast<Map<String, Object?>>().single;
      ctx.server.answers['POST /Items/e2/PlaybackInfo'] = {
        'PlaySessionId': 'p',
        'MediaSources': [
          {...version, 'Container': 'ts', 'TranscodingUrl': '/videos/e2/master.m3u8'},
        ],
      };

      await ctx.play(_newEpisode(2), from: const Duration(minutes: 5));

      final asked = ctx.server.to('/Items/e2/PlaybackInfo').last.body! as Map<String, Object?>;
      expect(asked['EnableDirectPlay'], !isAllowed);
      await ctx.finish();
    });
  }

  group('sleep timer', () {
    testWidgets('is set in the menu, and says when it stops', (tester) async {
      final ctx = await play(tester);
      const toMore = 8;
      await open(ctx, toMore);
      await ctx.choose('Sleep timer');
      await ctx.shoot('sleep');
      expect(ctx.choices, ['Off', '30 minutes', '60 minutes', '90 minutes', 'At the end of this episode']);
      await ctx.choose('30 minutes');
      await open(ctx, toMore);

      expect(find.text('Stops in 30m'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('asks in the last minute, and gives ten more', (tester) async {
      final ctx = await play(tester);
      await ctx.settle(const Duration(seconds: 6));
      final sleep = ctx.session.player.sleep..stopIn(const Duration(seconds: 58));
      await ctx.settle();
      expect(find.text('Stops in 0:57'), findsOneWidget);
      await ctx.shoot('sleep_offer');

      await ctx.press([select]);

      expect(find.textContaining('Stops in'), findsNothing);
      expect(sleep.left!.inMinutes, 10);
      expect(find.byType(PlayerScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('closes the video when the time is up', (tester) async {
      final ctx = await play(tester);
      ctx.session.player.sleep.stopIn(const Duration(seconds: 3));

      await ctx.settle(const Duration(seconds: 6));

      expect(find.byType(PlayerScreen), findsNothing);
      await ctx.finish();
    });
  });

  group('offers', () {
    testWidgets('to skip the intro have the remote while the controls are hidden', (tester) async {
      final ctx = await play(tester);
      await ctx.settle(const Duration(seconds: 6));
      await jump(ctx, const Duration(seconds: 31));
      expect(find.text('Skip intro'), findsOneWidget);
      await ctx.shoot('offer_skip');

      await ctx.press([select]);

      expect(ctx.platform.player.sessions.single.log.last, 'seek 90');
      await jump(ctx, const Duration(seconds: 91));
      expect(find.text('Skip intro'), findsNothing);
      await ctx.finish();
    });

    testWidgets('are put away with back, and the video goes on', (tester) async {
      final ctx = await play(tester);
      await ctx.settle(const Duration(seconds: 6));
      await jump(ctx, const Duration(seconds: 31));

      await ctx.back();

      expect(find.text('Skip intro'), findsNothing);
      expect(find.byType(PlayerScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('leave the remote where it is while someone is using the controls', (tester) async {
      final ctx = await play(tester);
      await ctx.press([up, down]);
      await jump(ctx, const Duration(seconds: 31));
      expect(find.text('Skip intro'), findsOneWidget);

      await ctx.press([select]);
      expect(find.text('French'), findsOneWidget);
      await ctx.back();
      await ctx.press([up, up, select]);

      expect(ctx.platform.player.sessions.single.log.last, 'seek 90');
      await ctx.finish();
    });

    testWidgets('follow what someone wants to happen with a part', (tester) async {
      final ctx = await play(tester);
      ctx.session.preferences.segmentAction(MediaSegmentType.intro).value = SegmentAction.skip;

      await jump(ctx, const Duration(seconds: 29));
      await jump(ctx, const Duration(seconds: 31));

      expect(ctx.platform.player.sessions.single.log.last, 'seek 90');
      expect(find.text('Skip intro'), findsNothing);
      await ctx.finish();
    });

    testWidgets('the next episode when the credits begin', (tester) async {
      final ctx = await play(tester);
      await ctx.settle(const Duration(seconds: 6));

      await jump(ctx, const Duration(minutes: 28, seconds: 1));
      expect(find.text('Up next in 1:59'), findsOneWidget);
      expect(find.text('Episode 2'), findsOneWidget);
      await ctx.shoot('offer_next');
      await ctx.press([select]);

      expect(ctx.platform.player.sessions, hasLength(2));
      expect(find.text('Up next in 1:59'), findsNothing);
      await ctx.finish();
    });

    testWidgets('the next episode only once', (tester) async {
      final ctx = await play(tester);
      await ctx.settle(const Duration(seconds: 6));
      await jump(ctx, const Duration(minutes: 28, seconds: 1));

      await ctx.press([right, select]);
      await jump(ctx, const Duration(minutes: 29));

      expect(find.textContaining('Up next'), findsNothing);
      expect(ctx.platform.player.sessions, hasLength(1));
      await ctx.finish();
    });
  });

  group('timeline', () {
    testWidgets('moves the mark first, and back puts it where it was', (tester) async {
      final ctx = await play(tester);
      await jump(ctx, const Duration(minutes: 9, seconds: 40));

      await tester.sendKeyEvent(right);
      await tester.pump();
      expect(find.text('10:10   The harbour'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await ctx.settle(const Duration(seconds: 2));

      expect(find.text('10:10   The harbour'), findsNothing);
      expect(ctx.platform.player.sessions.single.log, isNot(contains(startsWith('seek'))));
      expect(find.byType(PlayerScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('goes to the mark at once with select', (tester) async {
      final ctx = await play(tester);

      await tester.sendKeyEvent(right);
      await tester.sendKeyEvent(select);
      await tester.pump();

      expect(ctx.platform.player.sessions.single.log, ['play', 'seek 30']);
      await ctx.finish();
    });
  });

  group('menus', () {
    testWidgets('go to a chapter', (tester) async {
      final ctx = await play(tester);

      await open(ctx, 2);
      expect(find.text('Opening'), findsOneWidget);
      await ctx.shoot('chapters');
      await ctx.press([down, select]);

      expect(ctx.platform.player.sessions.single.log.last, 'seek 600');
      await ctx.finish();
    });

    testWidgets('show two subtitles at once, until the first is turned off', (tester) async {
      final ctx = await play(tester);
      await open(ctx, 1);
      expect(find.text('Second subtitles'), findsNothing);
      await ctx.press([down, select]);

      await ctx.press([select]);
      await ctx.press([down, down, select]);
      expect(find.text('Danish'), findsNothing);
      await ctx.press([down, select]);
      await jump(ctx, const Duration(seconds: 2));
      expect(find.text('Goddag'), findsOneWidget);
      expect(find.text('Guten Tag'), findsOneWidget);
      await ctx.shoot('second_subtitles');

      await ctx.press([select]);
      await ctx.press([up, select]);

      expect(find.text('Goddag'), findsNothing);
      expect(find.text('Guten Tag'), findsNothing);
      await ctx.finish();
    });

    testWidgets('keep subtitles beside the menu', (tester) async {
      final ctx = await play(tester);
      await open(ctx, 1);
      await ctx.press([down, select]);
      await jump(ctx, const Duration(seconds: 2));
      final middle = tester.getCenter(find.text('Goddag')).dx;

      await ctx.press([select]);

      expect(tester.getTopRight(find.text('Goddag')).dx, lessThan(tester.getTopLeft(find.text('Danish')).dx));
      await ctx.back();
      expect(tester.getCenter(find.text('Goddag')).dx, middle);
      await ctx.finish();
    });

    testWidgets('move subtitles in time while the video plays', (tester) async {
      final ctx = await play(tester);
      await open(ctx, 1);
      await ctx.press([down, select]);

      await ctx.press([right, right, right, right, right, select]);
      await ctx.choose('Subtitle timing and style');
      await ctx.shoot('subtitle_panel');
      await ctx.choose('Subtitle timing');
      await ctx.press([left, left, left]);
      expect(find.text('0.3 s earlier'), findsOneWidget);
      await ctx.shoot('subtitle_timing');
      await ctx.press([select]);

      expect(ctx.session.player.playback.subtitleOffset.value, const Duration(milliseconds: 300));
      expect(find.text('0.3 s earlier'), findsNothing);
      await ctx.finish();
    });

    testWidgets('change how subtitles look, and show it at once', (tester) async {
      final ctx = await play(tester);
      await open(ctx, 1);
      await ctx.press([down, select]);
      await jump(ctx, const Duration(seconds: 2));
      final size = tester.widget<Text>(find.text('Goddag')).style!.fontSize!;

      await ctx.press([right, right, right, right, right, select]);
      await ctx.choose('Subtitle timing and style');
      await ctx.choose('Size');
      await ctx.choose('120 %');

      expect(tester.widget<Text>(find.text('Goddag')).style!.fontSize, greaterThan(size));
      await ctx.finish();
    });

    testWidgets('find subtitles, add them and turn them on', (tester) async {
      final source = (_newEpisode(1)['MediaSources']! as List<Object?>).single! as Map<String, Object?>;
      final ctx = await play(
        tester,
        answers: {
          'GET /Localization/Cultures': [
            {'DisplayName': 'Afar', 'TwoLetterISOLanguageName': 'aa', 'ThreeLetterISOLanguageName': 'aar'},
            {'DisplayName': 'English', 'TwoLetterISOLanguageName': 'en', 'ThreeLetterISOLanguageName': 'eng'},
          ],
          'GET /Items/e1/RemoteSearch/Subtitles/eng': [
            {'Id': 'r1', 'Name': 'The.Series.S01E01', 'ProviderName': 'Subs', 'Format': 'srt', 'DownloadCount': 1200},
            {'Id': 'r2', 'Name': 'The.Series.S01E01.HI', 'ProviderName': 'Subs', 'Format': 'srt', 'IsHashMatch': true},
          ],
        },
      );
      await open(ctx, 1);
      await ctx.press([down, down, down, select]);
      expect(find.text('English'), findsOneWidget);
      await ctx.press([select]);
      expect(find.text('The.Series.S01E01'), findsOneWidget);
      await ctx.shoot('subtitles_found');

      ctx.server.answers['POST /Items/e1/RemoteSearch/Subtitles/r2'] = 204;
      ctx.server.answers['GET /Items/e1'] = {
        ..._newEpisode(1),
        'MediaSources': [
          {
            ...source,
            'MediaStreams': [
              ...source['MediaStreams']! as List<Object?>,
              {..._newSubtitle(5, 'English - External'), 'Path': '/media/e1.eng.srt'},
            ],
          },
        ],
      };
      await ctx.press([select]);
      await ctx.settle(const Duration(seconds: 3));

      expect(ctx.server.to('/Items/e1/RemoteSearch/Subtitles/r2'), hasLength(1));
      expect(ctx.session.player.playback.state.value.subtitleStream?.displayTitle, 'English - External');
      await ctx.finish();
    });

    testWidgets('leave out what someone may not do', (tester) async {
      final ctx = await play(
        tester,
        policy: UserPolicy.of(enableSubtitleManagement: false, enableVideoPlaybackTranscoding: false),
      );

      await open(ctx, 1);
      expect(find.text('Danish'), findsOneWidget);
      expect(find.text('Search for subtitles'), findsNothing);
      await ctx.back();
      await ctx.press([right, right, right, right, select]);

      expect(find.text('Speed'), findsOneWidget);
      expect(find.text('Quality'), findsNothing);
      expect(find.text('Version'), findsNothing);
      await ctx.finish();
    });

    testWidgets('change the speed, and with it the time of the end', (tester) async {
      final ctx = await play(tester);
      await open(ctx, 5);

      await ctx.choose('Speed');
      await ctx.press([down, down, select]);

      expect(ctx.platform.player.sessions.single.log.last, 'speed 2.0');
      expect(find.textContaining('Ends at 00:15'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('change the size of the picture', (tester) async {
      final ctx = await play(tester);
      await open(ctx, 5);

      await ctx.choose('Picture size');
      await ctx.press([down, select]);

      expect(ctx.platform.player.shape, PictureShape.zoom);
      await ctx.finish();
    });

    testWidgets('have the server help with a video that plays badly', (tester) async {
      final ctx = await play(tester);
      await open(ctx, 5);

      await ctx.choose('How it is played');
      await ctx.shoot('how_played');
      await ctx.choose('Converted by your server');

      final body = ctx.server.to('/Items/e1/PlaybackInfo').last.body! as Map<String, Object?>;
      expect(body, containsPair('AllowVideoStreamCopy', false));
      expect(ctx.session.player.playback.chosenDelivery, Delivery.converted);
      await ctx.finish();
    });

    testWidgets('choose another version, from the same place', (tester) async {
      final other = {
        ...(_newEpisode(1)['MediaSources']! as List<Object?>).single! as Map<String, Object?>,
        'Id': 'big',
        'Name': 'Large',
        'Size': 4200000000,
      };
      final item = _newEpisode(1, versions: [other]);
      final ctx = await play(
        tester,
        answers: {
          'GET /Items/e1': item,
          'GET /Items/big': {...item, 'Id': 'big'},
          'POST /Items/e1/PlaybackInfo': (ApiRequest request) => {
            'PlaySessionId': 'p',
            'MediaSources': (item['MediaSources']! as List<Object?>)
                .where((source) => (source! as Map)['Id'] == (request.body! as Map)['MediaSourceId'])
                .toList(),
          },
        },
      );
      await jump(ctx, const Duration(minutes: 5));
      await open(ctx, 5);

      await ctx.choose('Version');
      expect(find.textContaining('4.2 GB'), findsOneWidget);
      await ctx.shoot('versions');
      await ctx.press([down, select]);

      expect(ctx.session.player.playback.state.value.source?.id, 'big');
      expect(ctx.platform.player.sessions.last.log, contains('seek 300'));
      await ctx.finish();
    });

    testWidgets('go with the episode they belong to', (tester) async {
      final ctx = await play(tester);
      await ctx.settle(const Duration(seconds: 6));
      await jump(ctx, const Duration(minutes: 28, seconds: 1));
      await open(ctx, 0);
      await jump(ctx, _length);
      expect(find.text('French'), findsOneWidget);

      ctx.platform.player.sessions.last.sink.add(const PlayerEnded());
      await ctx.settle();

      expect(ctx.session.player.playback.state.value.item?.id, 'e2');
      expect(find.text('French'), findsNothing);
      await ctx.finish();
    });

    testWidgets('show what is played until back is pressed', (tester) async {
      final ctx = await play(tester);
      await open(ctx, 5);

      await ctx.choose('Playback information');
      expect(find.byType(PlaybackInfo), findsOneWidget);
      expect(find.text('The original file'), findsOneWidget);
      expect(find.textContaining('23.976\u00a0fps'), findsOneWidget);
      await ctx.shoot('playback_info');
      await ctx.back();
      expect(find.byType(PlaybackInfo), findsOneWidget);
      await ctx.back();

      expect(find.byType(PlaybackInfo), findsNothing);
      expect(find.byType(PlayerScreen), findsOneWidget);
      await ctx.finish();
    });
  });

  group('the queue', () {
    const toMore = 5;
    final three = {
      'GET /Items/e3': _newEpisode(3),
      'GET /Shows/series/Episodes': newPage([_newEpisode(1), _newEpisode(2), _newEpisode(3)]),
    };

    Future<TestContext> openQueue(WidgetTester tester) async {
      final ctx = await play(tester, answers: three);
      await open(ctx, toMore);
      await ctx.choose('Queue');
      return ctx;
    }

    List<String?> queueOf(TestContext ctx) => [
      for (final entry in ctx.session.player.queue.state.value.entries) entry.item.id,
    ];

    testWidgets('shows what is lined up, and goes to one of them', (tester) async {
      final ctx = await openQueue(tester);
      await ctx.shoot('video_queue');
      expect(find.text('1 of 3'), findsOneWidget);
      expect(shownSongs(tester), ['Episode 1', 'Episode 2', 'Episode 3']);
      expect(songRows(tester).singleWhere((row) => row.isPlaying).song?.id, 'e1');
      expect(focusedSong(tester), 'Episode 1');

      await ctx.press([down, down, select]);

      expect(find.byType(SongRow), findsNothing);
      expect(ctx.session.player.state.value.item?.id, 'e3');
      expect(find.byType(PlayerScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('leaves the video alone when the one that is on is chosen', (tester) async {
      final ctx = await openQueue(tester);

      await ctx.press([select]);

      expect(find.byType(SongRow), findsNothing);
      expect(ctx.platform.player.sessions, hasLength(1));
      await ctx.finish();
    });

    testWidgets('can be changed, without anything that would cover the video', (tester) async {
      final ctx = await openQueue(tester);
      await ctx.press([down]);
      await ctx.hold(select);
      expect(ctx.choices, ['Play', 'Play next', 'Move', 'Take out of the queue', 'Clear the queue']);

      await ctx.choose('Move');
      await ctx.press([down]);
      expect(queueOf(ctx), ['e1', 'e3', 'e2']);
      await ctx.back();
      expect(queueOf(ctx), ['e1', 'e2', 'e3']);
      await ctx.hold(select);
      await ctx.choose('Take out of the queue');

      expect(queueOf(ctx), ['e1', 'e3']);
      expect(focusedSong(tester), 'Episode 3');
      expect(ctx.session.player.state.value.item?.id, 'e1');
      await ctx.finish();
    });

    testWidgets('is not offered while there is one video', (tester) async {
      final ctx = await play(
        tester,
        answers: {
          'GET /Shows/series/Episodes': newPage([_newEpisode(1)]),
        },
      );
      await open(ctx, toMore);

      expect(ctx.choices, isNot(contains('Queue')));
      expect(ctx.choices, contains('Sleep timer'));
      await ctx.finish();
    });
  });

  testWidgets('asks whether anyone is still watching', (tester) async {
    final ctx = await play(tester);
    ctx.session.preferences.stillWatching.value = StillWatchingLimit.short;
    final session = ctx.platform.player.sessions.single;
    // A picture that stood still for so long would count as stuck.
    const step = Duration(seconds: 4);
    for (var watched = Duration.zero; watched < StillWatchingLimit.short.duration; watched += step) {
      session.position = Duration(seconds: watched.inSeconds % 8);
      await tester.pump(step);
    }
    await jump(ctx, _length);

    session.sink.add(const PlayerEnded());
    await ctx.settle();
    expect(find.text('Are you still watching?'), findsOneWidget);
    await ctx.shoot('still_watching');
    await ctx.settle(const Duration(minutes: 1));
    expect(ctx.platform.player.sessions, hasLength(1));
    await ctx.press([select]);

    expect(ctx.platform.player.sessions, hasLength(2));
    await ctx.finish();
  });

  testWidgets('says why a video does not play, and tries again', (tester) async {
    final ctx = await play(tester, policy: UserPolicy.of(enableMediaPlayback: false));
    expect(find.text('Try again'), findsOneWidget);
    await ctx.shoot('not_allowed');

    await ctx.back();

    expect(find.byType(PlayerScreen), findsNothing);
    expect(ctx.platform.player.sessions, isEmpty);
    await ctx.finish();
  });

  testWidgets('offers another way to play a video that does not play', (tester) async {
    final source = {
      ...(_newEpisode(1)['MediaSources']! as List<Object?>).single! as Map<String, Object?>,
      'TranscodingUrl': '/videos/e1/master.m3u8',
    };
    final ctx = await play(
      tester,
      answers: {
        'POST /Items/e1/PlaybackInfo': {
          'PlaySessionId': 'p',
          'MediaSources': [source],
        },
      },
    );
    for (var way = 0; way < Delivery.values.length; way++) {
      ctx.platform.player.sessions.last.sink.add(const PlayerFailed('no'));
      await ctx.settle();
    }
    expect(find.text("This video can't be played"), findsOneWidget);
    await ctx.shoot('unplayable');

    await ctx.press([right, select]);
    await ctx.choose('Repackaged by your server');

    expect(ctx.session.player.playback.state.value.phase, PlaybackPhase.playing);
    expect(ctx.session.player.playback.chosenDelivery, Delivery.repackaged);
    await ctx.finish();
  });

  for (final (what, request) in [('open', 'POST /Items/e2/PlaybackInfo'), ('be fetched', 'GET /Items/e2')]) {
    testWidgets('trying again plays what could not $what, also after a pause', (tester) async {
      final ctx = await play(tester);
      final answer = ctx.server.answers[request];
      ctx.server.answers[request] = 500;
      await ctx.press([LogicalKeyboardKey.mediaTrackNext]);
      expect(find.text('Try again'), findsOneWidget);
      await ctx.press([LogicalKeyboardKey.mediaPause]);

      ctx.server.answers[request] = answer;
      await ctx.press([select]);

      final PlaybackState(:item, :phase) = ctx.session.player.playback.state.value;
      expect((item?.id, phase), ('e2', PlaybackPhase.playing));
      await ctx.finish();
    });
  }

  testWidgets('a menu makes way when the video fails', (tester) async {
    final ctx = await play(tester);
    await open(ctx, 5);
    expect(find.text('Speed'), findsOneWidget);
    ctx.server.answers['POST /Items/e1/PlaybackInfo'] = 403;

    ctx.platform.player.sessions.single.sink.add(const PlayerFailed('gone'));
    await ctx.settle();
    expect(find.text('Try again'), findsOneWidget);
    expect(find.text('Speed'), findsNothing);
    final asked = ctx.server.to('/Items/e1/PlaybackInfo').length;
    await ctx.press([select]);

    expect(ctx.server.to('/Items/e1/PlaybackInfo'), hasLength(asked + 1));
    await ctx.finish();
  });

  testWidgets('the media keys work whatever has the remote', (tester) async {
    final ctx = await play(tester);
    await ctx.press([up, down]);

    await ctx.press([LogicalKeyboardKey.mediaPlayPause]);
    expect(ctx.platform.player.sessions.single.log.last, 'pause');
    await ctx.press([LogicalKeyboardKey.mediaPlayPause]);
    expect(ctx.platform.player.sessions.single.log.last, 'play');
    await ctx.press([LogicalKeyboardKey.mediaTrackNext]);
    expect(ctx.platform.player.sessions, hasLength(2));
    await ctx.press([LogicalKeyboardKey.mediaTrackPrevious]);

    expect(ctx.session.player.playback.state.value.item?.id, 'e1');
    await ctx.press([LogicalKeyboardKey.mediaStop]);
    expect(find.byType(PlayerScreen), findsNothing);
    await ctx.finish();
  });

  testWidgets('the media keys work through a menu', (tester) async {
    final ctx = await play(tester);
    await open(ctx, 0);
    final session = ctx.platform.player.sessions.single;

    await ctx.press([LogicalKeyboardKey.mediaPause]);
    expect(session.log.last, 'pause');
    await ctx.press([LogicalKeyboardKey.mediaPlay]);
    expect(session.log.last, 'play');
    expect(find.text('French'), findsOneWidget);
    await ctx.press([LogicalKeyboardKey.mediaStop]);

    expect(find.text('French'), findsNothing);
    expect(find.byType(PlayerScreen), findsNothing);
    await ctx.finish();
  });

  testWidgets('the play key starts the episode that is announced', (tester) async {
    final ctx = await play(tester, answers: {'GET /MediaSegments/e1': newPage([])});
    ctx.session.preferences.isNextOffered.value = false;
    await jump(ctx, _length);
    ctx.platform.player.sessions.last.sink.add(const PlayerEnded());
    await ctx.settle();
    expect(find.text('Episode 2'), findsOneWidget);

    await ctx.press([LogicalKeyboardKey.mediaPlayPause]);

    expect(ctx.platform.player.sessions, hasLength(2));
    await ctx.finish();
  });

  testWidgets('holding the key for the next one goes a single episode further', (tester) async {
    final ctx = await play(tester);
    ctx.server.answers['GET /Items/e3'] = _newEpisode(3);
    ctx.session.player.queue.add([BaseItemDto(_newEpisode(3))]);

    await ctx.hold(LogicalKeyboardKey.mediaTrackNext);

    expect(ctx.session.player.state.value.item?.id, 'e2');
    await ctx.finish();
  });

  testWidgets('shows that it is paused when someone comes back to the app', (tester) async {
    final ctx = await play(tester);
    await ctx.settle(const Duration(seconds: 6));
    expect(find.byType(PlayerControls), findsNothing);

    hideApp(tester);
    await ctx.settle();
    showApp(tester);
    await ctx.settle();

    expect(find.byType(PlayerControls), findsOneWidget);
    await ctx.shoot('paused_after_return');
    await ctx.press([select]);
    expect(ctx.session.player.playback.state.value.phase, PlaybackPhase.playing);
    await ctx.finish();
  });
}

Map<String, Object?> _newSegment(String type, {required Duration from, required Duration to}) => {
  'Id': type,
  'ItemId': 'e1',
  'Type': type,
  'StartTicks': from.inTicks,
  'EndTicks': to.inTicks,
};

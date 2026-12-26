import 'dart:async';

import 'package:client/components/button_tiles.dart';
import 'package:client/components/step_row.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'converting_server.dart';
import 'downloads_home.dart';

const _here = 'On this phone';

const _codecs = ['h264', 'hevc', 'av1'];

void main() {
  late Timer goingOn;

  Future<void> finish(DownloadsHome home) async {
    goingOn.cancel();
    await home.finish();
  }

  /// A film that was taken along smaller than it is on the server.
  Map<String, Object?> newCopied() {
    final film = newTitle('film9', name: 'The Lighthouse');
    final file = {...(film['MediaSources']! as List<Object?>).single! as Map<String, Object?>, 'Bitrate': 20000000};
    const facts = StreamFacts(codec: 'av1', width: 1920, height: 1080, bitrate: 3800000);
    final copy = TitleCopy(
      recipe: '/Videos/film9/stream.mp4?VideoCodec=av1',
      size: 4000000,
      isPictureKept: false,
      quality: const Quality.custom(CustomQuality(codec: 'av1', lines: 1080, most: 4000000)),
      promised: facts,
      made: facts,
    );
    return {
      ...film,
      'MediaSources': [copy.describe(MediaSourceInfo(file)).json],
    };
  }

  Future<DownloadsHome> watch(
    WidgetTester tester, {
    bool isServerAway = false,
    bool canConvert = true,
    bool isCopied = true,
    // Another one beside it, which only the server has and which is on.
    String? version,
  }) async {
    final own = isCopied ? newCopied() : newTitle('film9', name: 'The Lighthouse');
    final film = {
      ...own,
      'MediaSources': [
        ...own['MediaSources']! as List<Object?>,
        if (version != null) {...newFile(version, size: 9000000), 'Bitrate': 20000000},
      ],
    };
    final home = DownloadsHome(
      tester,
      films: [film],
      answers: {
        'GET /Users/Me': {
          'Id': 'u1',
          'Name': 'Zed',
          'Policy': {'EnableVideoPlaybackTranscoding': canConvert},
        },
      },
    )..have(['film9']);
    home.ctx.platform
      ..videoCodecs = _codecs
      ..segmentCodecs = _codecs;
    ConvertingServer(home.ctx, [film]);
    home.ctx.server.isAway = isServerAway;
    await home.start();
    goingOn = Timer.periodic(const Duration(milliseconds: 500), (_) {
      home.ctx.platform.player.sessions.lastOrNull?.position =
          const Duration(minutes: 5) + const Duration(milliseconds: 500) * goingOn.tick;
    });
    final chosen = version == null ? home.here.titles.single : BaseItemDto(film);
    unawaited(home.ctx.session.player.play(chosen, tracks: TrackChoice(sourceId: version)));
    await home.ctx.settle(const Duration(seconds: 2));
    return home;
  }

  Future<void> tap(DownloadsHome home, Finder what) async {
    await home.ctx.tester.tap(what);
    await home.ctx.settle();
  }

  Future<void> openQuality(DownloadsHome home) async {
    if (find.text('More').evaluate().isEmpty) {
      await home.ctx.tester.tapAt(const Offset(195, 200));
      await home.ctx.settle();
    }
    await tap(home, find.widgetWithText(ButtonTile, 'More'));
    await tap(home, find.text('Quality').last);
  }

  Playback playbackOf(DownloadsHome home) => home.ctx.session.player.playback;

  testWidgets('the list says first what is here, and that this is what plays', (tester) async {
    final home = await watch(tester);
    expect(playbackOf(home).isFromHere, isTrue);
    await openQuality(home);

    expect(home.ctx.choices.first, _here);
    expect(find.text('AV1 · 1080p · 3.8 Mbps'), findsOneWidget);
    expect(find.text('From your server'), findsOneWidget);
    expect(home.ctx.choices.last, 'Custom…');
    await home.ctx.shoot('here-list');
    await finish(home);
  });

  testWidgets('goes over to the one of the server, and back', (tester) async {
    final home = await watch(tester);
    await openQuality(home);
    await tap(home, find.text('Best for this phone'));
    expect(playbackOf(home).isFromHere, isFalse);
    expect(home.ctx.services.preferences.quality.value, Quality.best);

    await openQuality(home);
    await tap(home, find.text(_here));
    expect(playbackOf(home).isFromHere, isTrue);
    await finish(home);
  });

  testWidgets('another version from the server can go on in the one that is here', (tester) async {
    final home = await watch(tester, version: 'large');
    final playback = playbackOf(home);
    expect((playback.isFromHere, playback.state.value.source?.id), (false, 'large'));
    await openQuality(home);
    expect(home.ctx.choices.first, _here);
    expect(find.text('AV1 · 1080p · 3.8 Mbps'), findsOneWidget);
    await home.ctx.shoot('here-other-version');

    await tap(home, find.text(_here));
    expect((playback.isFromHere, playback.state.value.source?.id), (true, 'film9'));
    await finish(home);
  });

  testWidgets('one that somebody puts together comes from the server', (tester) async {
    final home = await watch(tester);
    await openQuality(home);
    await tester.drag(find.text('Up to 8 Mbps'), const Offset(0, -500));
    await home.ctx.settle();
    await tap(home, find.text('Custom…'));
    expect(find.byType(StepRow), findsNWidgets(3));
    await home.ctx.shoot('here-custom');
    await tap(home, find.text('Use this quality'));

    expect(playbackOf(home).isFromHere, isFalse);
    expect(playbackOf(home).state.value.custom, isNotNull);
    await finish(home);
  });

  testWidgets('without the server there is only the one here', (tester) async {
    final home = await watch(tester, isServerAway: true);
    await openQuality(home);

    expect(home.ctx.choices, [_here]);
    await home.ctx.shoot('here-alone');
    await finish(home);
  });

  testWidgets('whoever may not have anything converted can still watch the file of the server', (tester) async {
    final home = await watch(tester, canConvert: false);
    await openQuality(home);

    expect(home.ctx.choices, [_here, 'Best for this phone']);
    await finish(home);
  });

  testWidgets('a file that is here as it is says what it is', (tester) async {
    final home = await watch(tester, isCopied: false);
    await openQuality(home);

    expect(home.ctx.choices.first, _here);
    expect(find.text('H.264 · 1080p'), findsOneWidget);
    await finish(home);
  });
}

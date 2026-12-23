import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'pgs_file.dart';
import 'playback_test.dart' show TestContext, testCapabilities;

const _minute = Duration(minutes: 1);
const _pgs = 6;
const _drawnIn = 'Encode';

/// How far the picture on screen is from the left. Null when there is none.
int? _shown(TestContext ctx) => ctx.sut.subtitlePictures.value?.pictures.firstOrNull?.left;

/// How the server was last asked to deliver the subtitles of discs.
Object? _delivery(TestContext ctx) {
  final profile = ctx.bodies('/Items/item1/PlaybackInfo').last['DeviceProfile']! as Map<String, Object?>;
  final formats = (profile['SubtitleProfiles']! as List<Object?>).cast<Map<String, Object?>>();
  return formats.firstWhere((format) => format['Format'] == 'pgssub')['Method'];
}

void main() {
  /// In the second minute, two seconds of a picture every ten seconds. Then so many that nobody reads them all at
  /// once, and another one after an hour.
  Future<TestContext> newPlaying({Duration from = _minute, bool isDirect = true}) async {
    final film = PgsFile();
    for (final second in [60, 70, 80, 90, 100, for (var i = 0; i < 40; i++) 600 + i * 10, 3600]) {
      film.block(second, left: second ~/ 10);
      if (second >= 600) {
        film.add(PgsFile.newFiller(20000));
      }
    }
    final ctx = TestContext(isDirect: isDirect);
    ctx.files.files['/Videos/item1/source1/Subtitles/$_pgs/Stream.pgssub'] = film.take();
    await ctx.sut.start(ctx.item, from: from);
    return ctx;
  }

  for (final (codec, facts, isDrawnIn) in [
    ('PGSSUB', {'IsTextSubtitleStream': false, 'SupportsExternalStream': true}, false),
    ('PGSSUB', {'IsTextSubtitleStream': false}, false),
    ('PGSSUB', {'IsTextSubtitleStream': false, 'SupportsExternalStream': false}, true),
    ('DVDSUB', {'IsTextSubtitleStream': false, 'SupportsExternalStream': false}, true),
    ('subrip', {'IsTextSubtitleStream': true, 'SupportsExternalStream': true}, false),
  ]) {
    test('${isDrawnIn ? 'leaves' : 'does not leave'} $codec with $facts to the server', () {
      final planner = PlaybackPlanner(client: FakeServer(const {}).client(), findCapabilities: () => testCapabilities);

      expect(planner.isDrawnIn(MediaStream({'Codec': codec, ...facts})), isDrawnIn);
    });
  }

  test('shows them without touching the video', () async {
    final ctx = await newPlaying();

    await ctx.sut.selectSubtitle(_pgs);
    await ctx.settle();
    expect(_shown(ctx), 6);
    await ctx.sut.selectSubtitle(null);

    expect(ctx.sut.subtitlePictures.value, isNull);
    expect(ctx.player.sessions, hasLength(1));
    expect(_delivery(ctx), 'External');
  });

  test('changes them on time, not only when the position is next read', () async {
    final ctx = await newPlaying(from: const Duration(seconds: 69, milliseconds: 960));
    await ctx.sut.selectSubtitle(_pgs);
    await ctx.settle();
    expect(_shown(ctx), isNull);

    await Future<void>.delayed(const Duration(milliseconds: 120));

    expect(_shown(ctx), 7);
  });

  test('follows a jump, and the offset', () async {
    final ctx = await newPlaying();
    await ctx.sut.selectSubtitle(_pgs);

    await ctx.sut.seekTo(const Duration(hours: 1));
    await ctx.settle();
    expect(_shown(ctx), 360);
    await ctx.sut.seekTo(const Duration(seconds: 78));
    await ctx.settle();
    expect(_shown(ctx), isNull);
    ctx.sut.setSubtitleOffset(const Duration(seconds: 2));
    await ctx.settle();

    expect(_shown(ctx), 8);
  });

  test('takes turns with text', () async {
    final ctx = await newPlaying();
    await ctx.sut.selectSubtitle(3);
    await ctx.sut.selectSecondSubtitle(5);

    await ctx.sut.selectSubtitle(_pgs);
    await ctx.settle();
    expect((_shown(ctx), ctx.sut.subtitle.value.isEmpty), (6, true));
    expect(ctx.sut.state.value.secondSubtitleIndex, isNull);
    await ctx.sut.selectSecondSubtitle(5);
    expect(ctx.sut.state.value.secondSubtitleIndex, isNull);
    await ctx.sut.selectSubtitle(3);

    expect((_shown(ctx), ctx.sut.subtitle.value.main.text), (null, 'Hello'));
    expect(ctx.player.sessions, hasLength(1));
  });

  test('can only be moved in time while the app draws them', () async {
    final ctx = await newPlaying();
    expect(ctx.sut.canShiftSubtitles, isFalse);

    for (final (index, canShift) in [(3, true), (4, false), (_pgs, true)]) {
      await ctx.sut.selectSubtitle(index);

      expect(ctx.sut.canShiftSubtitles, canShift);
    }
  });

  group('that the server is still getting out of the file', () {
    Future<TestContext> newWaiting({required int tries}) async {
      final ctx = await newPlaying();
      var asked = 0;
      ctx.files
        ..failure = const ServerUnreachable('No answer in time')
        ..onRead = () {
          ctx.now = ctx.now.add(busyServerDelay);
          if (++asked >= tries) {
            ctx.files.failure = null;
          }
        };
      return ctx;
    }

    test('come as soon as it has them', () async {
      final ctx = await newWaiting(tries: 40);

      await ctx.sut.selectSubtitle(_pgs);
      await ctx.settle();

      expect(_shown(ctx), 6);
      expect(ctx.notices, [PlaybackNotice.subtitlesSlow]);
      expect(ctx.sut.canDrawInSubtitles, isFalse);
    });

    test('can be drawn in by the server at once, until other ones are chosen', () async {
      final ctx = await newPlaying();
      final asked = Completer<void>();
      ctx.files.onRead = asked.complete;
      final selected = ctx.sut.selectSubtitle(_pgs);
      expect(ctx.sut.canDrawInSubtitles, isTrue);

      await ctx.sut.drawInSubtitles();
      await selected;
      await ctx.settle();
      expect((_delivery(ctx), _shown(ctx)), (_drawnIn, null));
      expect(ctx.bodies('/Items/item1/PlaybackInfo').last, containsPair('SubtitleStreamIndex', _pgs));
      expect((ctx.sut.canDrawInSubtitles, ctx.sut.canShiftSubtitles), (false, false));
      await ctx.sut.selectSubtitle(3);
      await ctx.settle();

      expect((_delivery(ctx), ctx.sut.subtitle.value.main.text), ('External', 'Hello'));
    });

    test('are drawn in also after someone chose the original, until they choose that again', () async {
      final ctx = await newPlaying(isDirect: false);
      await ctx.sut.selectDelivery(Delivery.original);
      await ctx.sut.selectSubtitle(_pgs);
      expect(ctx.player.current.isConverted, isFalse);

      await ctx.sut.drawInSubtitles();
      expect((ctx.player.current.isConverted, _delivery(ctx)), (true, _drawnIn));

      await ctx.sut.selectDelivery(Delivery.original);
      expect((ctx.player.current.isConverted, _delivery(ctx)), (false, 'External'));
    });

    test('stay drawn in at another quality, but not in the next video', () async {
      final ctx = await newPlaying();
      await ctx.sut.selectSubtitle(_pgs);
      await ctx.sut.drawInSubtitles();

      await ctx.sut.setMaxBitrate(4000000);
      expect(_delivery(ctx), _drawnIn);
      await ctx.sut.start(ctx.item, tracks: const TrackChoice(subtitleIndex: _pgs));

      expect(_delivery(ctx), 'External');
    });
  });

  test('says so when the server has none, and leaves the way out', () async {
    final ctx = await newPlaying();
    ctx.files.failure = const RequestRejected(500, '/Stream.pgssub');

    await ctx.sut.selectSubtitle(_pgs);
    await ctx.settle();

    expect(ctx.notices, [PlaybackNotice.subtitlesFailed]);
    expect(ctx.sut.canDrawInSubtitles, isTrue);
  });

  group('when the server goes away', () {
    Future<TestContext> newAway() async {
      final ctx = await newPlaying();
      await ctx.sut.selectSubtitle(_pgs);
      await ctx.settle();
      ctx.files.failure = const ServerUnreachable('');
      await ctx.sut.seekTo(const Duration(minutes: 59, seconds: 55));
      await ctx.settle();
      return ctx;
    }

    test('go on when it is back', () async {
      final ctx = await newAway();
      ctx.files.failure = null;

      await ctx.advance(retryDelay + const Duration(milliseconds: 500));

      expect(_shown(ctx), 360);
      expect(ctx.notices, isEmpty);
    });

    test('are given up in the end, and the server can draw them in', () async {
      final ctx = await newAway();

      for (var i = 0; i < pgsTries; i++) {
        await ctx.advance(retryDelay);
      }

      expect(ctx.notices, [PlaybackNotice.subtitlesFailed]);
      expect(ctx.sut.canDrawInSubtitles, isTrue);
    });
  });
}

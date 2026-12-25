import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'growing_session_test.dart' show FakeRelay;
import 'playback_test.dart' as playback;

const _roomyCapabilities = PlaybackCapabilities(
  containers: ['mov', 'mp4'],
  video: [VideoSupport(codec: 'h264')],
  audioCodecs: ['aac'],
  segmentFormat: SegmentFormat.ts,
  segmentVideoCodecs: ['h264'],
  segmentAudioCodecs: ['aac'],
  room: (bytes: 64000000, length: Duration(seconds: 35), pieces: Duration(seconds: 18)),
);

/// A channel with pieces of [pieceLength] seconds, looked at once a second. The picture is a piece and five seconds
/// behind the end of the newest one, and stands still where there is no more.
class _Context {
  _Context({this.pieceLength = 3, int? piecesAhead}) {
    relay.seconds = List.filled(5, pieceLength);
    session = GrowingSession(
      uri: Uri.parse('http://server/videos/c1/master.m3u8'),
      player: player,
      relay: relay,
      now: () => now,
      canPlayerSeek: true,
      piecesAhead: piecesAhead,
    );
  }

  final double pieceLength;
  final player = playback.FakePlayer();
  final relay = FakeRelay();
  late final GrowingSession session;
  var now = DateTime.utc(2026);
  late LiveView view = (videoId: 'c1', session: session, jumps: 0, finished: null);
  bool isStalled = false;

  /// Where the pieces of a finished video begin, and how often someone wanted to know.
  List<Duration> starts = const [];
  int startsAsked = 0;
  Completer<void>? holdStarts;

  /// Up to where the server has a finished video ready, if it says so.
  Duration? made;
  late final sut = LiveStats(
    find: () => view,
    isStalled: () => isStalled,
    findStarts: () async {
      startsAsked++;
      await holdStarts?.future;
      return starts;
    },
    countOthers: () => others,
    relay: relay,
    now: () => now,
    room: (bytes: 64000000, length: const Duration(seconds: 35), pieces: const Duration(seconds: 18)),
  );
  double _waiting = 0;

  /// Bytes that came in for something else.
  int others = 0;

  LiveSample get last => sut.samples.value.last;

  /// The seconds on the server that were not shown yet.
  double get left => relay.seconds.fold(0.0, (sum, piece) => sum + piece) - _shown;
  double get _shown => player.current.position.inMilliseconds / Duration.millisecondsPerSecond;

  Arrival get arrival => player.current.arrival;

  set arrival(Arrival arrival) => player.current.arrival = arrival;

  List<T> all<T>(T Function(LiveSample look) value) => [...sut.samples.value.map(value)];

  /// In seconds, wherever it was known.
  Iterable<double> get behind => [
    for (final behind in all((look) => look.behindLive).nonNulls)
      behind.inMilliseconds / Duration.millisecondsPerSecond,
  ];

  Future<void> start() async {
    await session.prepare();
    await session.play();
    player.current.position = Duration(milliseconds: ((pieceLength * 4 - 5) * 1000).round());
    // The first look has the list read, and the next one knows what it says.
    await measure();
  }

  Future<void> measure() async {
    await sut.measure(made: made);
    await pumpEventQueue();
  }

  /// Lets a second pass and looks. Of a channel, [comesIn] of that second reach the server.
  Future<void> look({double comesIn = 1, int? bytes}) async {
    now = now.add(liveStatsRefresh);
    player.current.position += Duration(milliseconds: (min(1.0, left) * 1000).round());
    for (_waiting += comesIn; _waiting >= pieceLength; _waiting -= pieceLength) {
      relay.seconds = [...relay.seconds, pieceLength];
    }
    if (bytes != null) {
      arrival = Arrival(received: (arrival.received ?? 0) + bytes, buffered: arrival.buffered);
    }
    await measure();
  }

  Future<void> lookFor(int seconds, {double comesIn = 1, int? bytes}) async {
    for (var i = 0; i < seconds; i++) {
      await look(comesIn: comesIn, bytes: bytes);
    }
  }
}

void main() {
  group('measure', () {
    test('keeps the looks of the last minute, oldest first', () async {
      final ctx = _Context();
      await ctx.start();
      await ctx.lookFor(90);

      final times = ctx.all((look) => look.at);
      expect(times, hasLength(liveStatsWindow.inSeconds + 1));
      expect((times.first, times.last), (ctx.now.subtract(liveStatsWindow), ctx.now));
    });

    test('drops looks from the future when the clock of the device is put back', () async {
      final ctx = _Context();
      await ctx.start();
      await ctx.lookFor(5);

      ctx.now = ctx.now.subtract(const Duration(hours: 2));
      await ctx.measure();

      expect(ctx.sut.samples.value, hasLength(1));
      expect(ctx.last.incoming, isNull);
    });

    test('does nothing while the last look still runs', () async {
      final ctx = _Context();
      await ctx.start();
      final hold = ctx.player.current.holdPosition = Completer();

      ctx.now = ctx.now.add(liveStatsRefresh);
      unawaited(ctx.sut.measure());
      await ctx.look();
      expect(ctx.sut.samples.value, hasLength(1));
      hold.complete(Duration.zero);
      await pumpEventQueue();

      expect(ctx.sut.samples.value, hasLength(2));
    });

    test('counts what came in up to the moment the player answers, however long that takes', () async {
      final ctx = _Context();
      await ctx.start();
      ctx.arrival = Arrival(received: 1000000);
      await ctx.look();
      final hold = ctx.player.current.holdPosition = Completer();

      ctx.now = ctx.now.add(liveStatsRefresh);
      final look = ctx.sut.measure();
      await pumpEventQueue();
      ctx
        ..now = ctx.now.add(liveStatsRefresh)
        ..arrival = Arrival(received: 3000000);
      hold.complete(Duration.zero);
      await look;

      expect(ctx.last.incoming, 8000000);
    });

    test('survives a player that is going away, and knows nothing then', () async {
      final ctx = _Context();
      await ctx.start();
      await ctx.look();
      ctx.arrival = Arrival(received: 1, buffered: const Duration(seconds: 8));
      ctx.view = (videoId: 'c1', session: _GoneSession(), jumps: 0, finished: null);

      await ctx.look();

      expect((ctx.last.incoming, ctx.last.behindLive, ctx.last.buffered), (null, null, null));
    });

    for (final (name, jumps) in [('is on its way to another place', null), ('does not answer', 0)]) {
      test('goes on, and says nothing old, while a player $name', () async {
        final timers = HeldTimers();
        await timers.run(() async {
          final ctx = _Context();
          await ctx.start();
          await ctx.look();
          ctx.view = (videoId: 'c1', session: ctx.session, jumps: jumps, finished: null);
          ctx.player.current.holdPosition = Completer();
          final before = ctx.sut.samples.value.length;

          for (var i = 0; i < 3; i++) {
            ctx.now = ctx.now.add(liveStatsRefresh);
            unawaited(ctx.sut.measure());
            await (jumps == null ? pumpEventQueue() : timers.elapse(positionLimit));
          }

          expect(ctx.sut.samples.value, hasLength(before + 3));
          expect((ctx.last.behindLive, ctx.last.buffered), (null, null));
        });
      });
    }

    test('drops an answer about what is no longer on', () async {
      final ctx = _Context();
      await ctx.start();
      final hold = ctx.player.current.holdPosition = Completer();

      final look = ctx.sut.measure();
      ctx.view = (videoId: 'c2', session: null, jumps: 0, finished: null);
      hold.complete(Duration.zero);
      await look;
      expect(ctx.sut.samples.value, hasLength(1));
      await ctx.measure();

      expect((ctx.sut.samples.value.length, ctx.last.behindLive), (1, null));
    });

    test('has nothing to tell when nothing is on', () async {
      final ctx = _Context();
      await ctx.start();
      ctx.view = (videoId: null, session: null, jumps: 0, finished: null);

      await ctx.measure();

      expect(ctx.sut.samples.value, isEmpty);
    });
  });

  group('keepUp', () {
    /// A film in pieces of 3 seconds, and a player that asks for the next one with 18 seconds left.
    _Context newFilm() {
      final ctx = _Context()
        ..starts = [for (var i = 0; i < 1000; i++) Duration(seconds: i * 3)]
        ..made = const Duration(seconds: 2900);
      ctx.view = (
        videoId: 'm1',
        session: playback.FakeSession(Uri.parse('http://server/film.m3u8'), ctx.player),
        jumps: 0,
        finished: (bitrate: 12000000, length: const Duration(seconds: 3000), speed: 1, isWhole: false),
      );
      return ctx;
    }

    Future<void> watch(_Context ctx, int seconds, {bool isOpen = false}) async {
      final film = ctx.view.session! as playback.FakeSession;
      for (var i = 0; i < seconds; i++) {
        final isPiece = film.position.inSeconds % 3 == 0;
        ctx.now = ctx.now.add(liveStatsRefresh);
        film
          ..position += liveStatsRefresh
          ..arrival = Arrival(received: (film.arrival.received ?? 0) + (isPiece ? 3000000 : 0));
        await (isOpen ? ctx.measure() : ctx.sut.keepUp());
      }
    }

    for (final (what, isJudged, isWhole, isResting, looks) in [
      ('twice as often when no rest was seen for a while', true, false, false, 20),
      ('once a second while the player rests now and then', true, false, true, 10),
      ('once a second where nothing is judged by it', false, false, false, 10),
      ('once a second at a file, which says itself what waits', true, true, false, 10),
    ]) {
      test('looks $what', () async {
        final ctx = newFilm();
        final (:bitrate, :length, :speed, isWhole: _) = ctx.view.finished!;
        final film = ctx.view.session! as playback.FakeSession;
        ctx.view = (
          videoId: 'm1',
          session: film,
          jumps: 0,
          finished: (bitrate: bitrate, length: length, speed: speed, isWhole: isWhole),
        );

        for (var tick = 1; tick <= 40; tick++) {
          ctx.now = ctx.now.add(liveStatsRefresh ~/ 2);
          film
            ..position += liveStatsRefresh ~/ 2
            ..arrival = Arrival(received: (film.arrival.received ?? 0) + (isResting && tick % 8 < 3 ? 0 : 750000));
          await ctx.sut.keepUp(isJudged: isJudged);
        }

        final since = ctx.now.subtract(const Duration(seconds: 10));
        expect(ctx.all((look) => look.at).where((at) => at.isAfter(since)), hasLength(looks));
      });
    }

    test('lets someone who opens the view see how much there was before', () async {
      final ctx = newFilm();
      await watch(ctx, 700);
      expect(ctx.all((look) => look.buffered), everyElement(isNull));
      expect(ctx.startsAsked, 0);

      await watch(ctx, 5, isOpen: true);

      expect(ctx.startsAsked, 1);
      final buffered = ctx.all((look) => look.buffered);
      expect(buffered, hasLength(liveStatsWindow.inSeconds + 1));
      expect(buffered, everyElement(allOf(isNotNull, isA<Duration>())));
      expect(buffered.nonNulls.map((left) => left.inSeconds), everyElement(inInclusiveRange(17, 21)));
    });

    test('guesses how much there is at least while nobody can be certain', () async {
      final ctx = newFilm();

      await watch(ctx, 60);

      expect(ctx.last.buffered, isNull);
      expect(ctx.last.least!.inSeconds, inInclusiveRange(16, 19));
    });

    test('leaves out what the device has fetched beside the player', () async {
      final ctx = newFilm();
      final film = ctx.view.session! as playback.FakeSession;
      Future<void> look(int bytes, {int others = 0}) async {
        ctx.now = ctx.now.add(liveStatsRefresh);
        ctx.others += others;
        film.arrival = Arrival(received: (film.arrival.received ?? 0) + bytes);
        await ctx.sut.keepUp();
      }

      final second = (12000000 / 8 * lineOverhead).round();
      await look(0);
      await look(second * 4);
      expect(ctx.last.least!.inMilliseconds, closeTo(4000, 10));
      // The device has counted all of it, and the app only some.
      await look(second * 5, others: 12000000 ~/ 8 * 2);
      expect(ctx.last.least!.inMilliseconds, closeTo(7000, 10));

      await look(second, others: 12000000 ~/ 8 * 4);

      expect(ctx.last.least!.inMilliseconds, closeTo(7000, 10));
    });

    test('says no more is there than the server has made, for as long as someone says how much that is', () async {
      final ctx = newFilm();
      await watch(ctx, 60, isOpen: true);
      final film = ctx.view.session! as playback.FakeSession;

      ctx.now = ctx.now.add(liveStatsRefresh);
      final made = film.position + const Duration(seconds: 2);
      await ctx.sut.measure(made: made);
      expect(ctx.last.buffered, const Duration(seconds: 2));

      await watch(ctx, 60, isOpen: true);
      await ctx.sut.measure(made: film.position + const Duration(seconds: 17));
      await watch(ctx, 60);
      ctx.made = const Duration(seconds: 3000);
      await watch(ctx, 1, isOpen: true);
      expect(ctx.last.buffered, greaterThan(const Duration(seconds: 15)));
    });

    test('shows again what there was meanwhile, to someone who opens the view a second time', () async {
      final ctx = newFilm();
      await watch(ctx, 60, isOpen: true);
      await watch(ctx, 300);

      await watch(ctx, 1, isOpen: true);

      expect(ctx.startsAsked, 2);
      expect(ctx.all((look) => look.buffered?.inSeconds), everyElement(inInclusiveRange(17, 21)));
    });

    test('shows what there was near the end, when the server has all of it ready', () async {
      final ctx = newFilm()..made = const Duration(seconds: 3000);
      (ctx.view.session! as playback.FakeSession).position = const Duration(seconds: 2900);
      await watch(ctx, 75);

      await watch(ctx, 1, isOpen: true);

      expect(ctx.all((look) => look.buffered), everyElement(isNotNull));
    });

    test('takes pieces that come one by one for those of a full player only if the server is far ahead', () async {
      final ctx = newFilm();
      final film = ctx.view.session! as playback.FakeSession;
      await watch(ctx, 60);

      ctx.made = null;
      await watch(ctx, 5, isOpen: true);
      expect(ctx.startsAsked, 0);
      expect(ctx.all((look) => look.buffered), everyElement(isNull));

      ctx.made = film.position + const Duration(seconds: 20);
      await watch(ctx, 1, isOpen: true);
      expect(ctx.startsAsked, 1);
      expect(ctx.all((look) => look.buffered), everyElement(isNull));
    });

    test('goes on when the server has all of it ready and says no more', () async {
      final ctx = newFilm();
      Future<void> ask(double? percent) async {
        ctx.sut.hear(TranscodingInfo.of(completionPercentage: percent), asked: ctx.view);
        for (var i = 0; i < 3; i++) {
          ctx.made = ctx.sut.conversion.made;
          await watch(ctx, 1, isOpen: true);
        }
      }

      await ask(97);
      for (var i = 0; i < 30; i++) {
        await ask(null);
      }

      expect(ctx.all((look) => look.buffered), everyElement(isNotNull));
    });

    group('hear', () {
      const silence = TranscodingInfo({});

      test('leaves out an answer about what was on before', () {
        final ctx = newFilm();
        final before = ctx.view;
        ctx.view = (videoId: before.videoId, session: before.session, jumps: 1, finished: before.finished);

        ctx.sut.hear(TranscodingInfo.of(completionPercentage: 20), asked: before);

        expect(ctx.sut.conversion.percent, isNull);
      });

      for (final (name, change) in <(String, LiveView Function(LiveView))>[
        ('before the first picture', (on) => (videoId: on.videoId, session: null, jumps: 0, finished: on.finished)),
        (
          'on the way to another place',
          (on) => (videoId: on.videoId, session: on.session, jumps: null, finished: on.finished),
        ),
        (
          'of a video that has no end yet',
          (on) => (videoId: on.videoId, session: on.session, jumps: 0, finished: null),
        ),
      ]) {
        test('takes silence for nothing $name', () {
          final ctx = newFilm();
          ctx.view = change(ctx.view);

          for (var i = 0; i < 5; i++) {
            ctx.sut.hear(silence, asked: ctx.view);
            ctx.now = ctx.now.add(conversionSilence);
          }

          expect(ctx.sut.conversion.percent, isNull);
        });
      }
    });

    test('takes the pieces once, however often they were asked for', () async {
      final ctx = newFilm()..holdStarts = Completer();
      await watch(ctx, 60);
      await watch(ctx, pieceListRest.inSeconds + 2, isOpen: true);
      expect(ctx.startsAsked, 2);

      ctx.holdStarts!.complete();
      await pumpEventQueue();
      await watch(ctx, 1);

      expect(ctx.last.buffered, isNotNull);
    });

    test('starts over after a jump, and does not take the pieces of what was on before', () async {
      final ctx = newFilm()..holdStarts = Completer();
      await watch(ctx, 60, isOpen: true);
      final LiveView(:videoId, :session, :finished) = ctx.view;
      final (starts, before, asked) = (ctx.starts, ctx.holdStarts!, ctx.startsAsked);

      ctx.view = (videoId: videoId, session: session, jumps: 1, finished: finished);
      ctx.holdStarts = Completer();
      await watch(ctx, 1, isOpen: true);
      expect(ctx.startsAsked, asked + 1);
      ctx.starts = const [Duration.zero];
      before.complete();
      await pumpEventQueue();
      ctx.starts = starts;
      ctx.holdStarts!.complete();
      ctx.holdStarts = null;
      await watch(ctx, 60, isOpen: true);
      expect(ctx.last.buffered, isNotNull);

      ctx.view = (videoId: videoId, session: session, jumps: 2, finished: finished);
      await watch(ctx, 3, isOpen: true);

      expect(ctx.last.buffered, isNull);
    });

    test('is content with a look that somebody else just took', () async {
      final ctx = newFilm();
      await watch(ctx, 3);

      ctx.now = ctx.now.add(liveStatsRefresh ~/ 2);
      await ctx.sut.keepUp();
      expect(ctx.sut.samples.value, hasLength(3));
      ctx.now = ctx.now.add(liveStatsRefresh ~/ 2);
      await ctx.sut.keepUp();

      expect(ctx.sut.samples.value, hasLength(4));
    });

    test('leaves alone what is still being made', () async {
      final ctx = _Context();
      await ctx.session.prepare();
      final reads = ctx.relay.reads.length;

      for (var i = 0; i < 10; i++) {
        ctx.now = ctx.now.add(liveStatsRefresh);
        await ctx.sut.keepUp();
        await pumpEventQueue();
      }

      expect(ctx.sut.samples.value, isEmpty);
      expect(ctx.relay.reads, hasLength(reads));
    });
  });

  group('incoming', () {
    test('is what reached the device since the look before, in bits per second', () async {
      final ctx = _Context();
      await ctx.start();
      await ctx.look(bytes: 9000000);
      await ctx.look(bytes: 1000000);
      await ctx.look(bytes: 0);
      ctx.now = ctx.now.add(liveStatsRefresh);
      await ctx.look(bytes: 1000000);

      expect(ctx.all((look) => look.incoming), [null, null, 8000000, 0, 4000000]);
    });

    test('took a share of the time, where the player says for how long', () async {
      final ctx = _Context();
      await ctx.start();
      for (final (bytes, busy) in [(0, 0), (1000000, 250), (1000000, 250), (3000000, 1250), (4000000, 3000)]) {
        ctx
          ..now = ctx.now.add(liveStatsRefresh)
          ..arrival = Arrival(
            received: bytes,
            busy: Duration(milliseconds: busy),
          );
        await ctx.sut.measure();
      }

      expect(ctx.all((look) => look.busy).skip(ctx.sut.samples.value.length - 4), [0.25, 0, 1, 1]);
    });

    for (final (name, interrupt) in <(String, void Function(_Context ctx))>[
      ('a jump', (ctx) => ctx.view = (videoId: 'c1', session: ctx.session, jumps: 1, finished: null)),
      (
        'a player that was opened again',
        (ctx) => ctx.view = (videoId: 'c1', session: _OtherSession(ctx), jumps: 0, finished: null),
      ),
      ('going to another channel', (ctx) => ctx.view = (videoId: 'c2', session: ctx.session, jumps: 0, finished: null)),
      ('a player that counts from the beginning', (ctx) => ctx.arrival = Arrival(received: 0)),
    ]) {
      test('starts afresh after $name, without a leap', () async {
        final ctx = _Context();
        await ctx.start();
        await ctx.lookFor(10, bytes: 1000000);
        interrupt(ctx);

        await ctx.look(bytes: 2500000);
        expect((ctx.last.incoming, ctx.last.averageIncoming), (null, null));
        await ctx.lookFor(3, bytes: 2000000);
        expect((ctx.last.incoming, ctx.last.averageIncoming), (16000000, null));
        await ctx.look(bytes: 2000000);

        expect((ctx.last.incoming, ctx.last.averageIncoming), (16000000, 16000000));
      });
    }

    test('is unknown while the player is on its way to another place', () async {
      final ctx = _Context();
      await ctx.start();
      await ctx.lookFor(2, bytes: 1000000);
      ctx.view = (videoId: 'c1', session: ctx.session, jumps: null, finished: null);

      await ctx.lookFor(3, bytes: 1000000);

      expect(ctx.all((look) => look.incoming), [null, null, 8000000, null, null, null]);
      expect(ctx.last.behindLive, isNull);
    });

    test('on average stays put although the pieces come one at a time', () async {
      final ctx = _Context();
      await ctx.start();
      final averages = <int?>[];
      for (var i = 0; i < 10; i++) {
        await ctx.look(bytes: 0);
        await ctx.look(bytes: 0);
        await ctx.look(bytes: 7500000);
        averages.add(ctx.last.averageIncoming);
      }

      expect(averages.skip(4).toSet(), {20000000});
    });

    /// Follows a channel of 20 Mbps for two minutes, whose pieces come over a line of [line] Mbps. In megabits a second.
    Future<List<double?>> follow(_Context ctx, {required double every, required double bits, double line = 100}) async {
      double receivedBy(double second) {
        final piece = second ~/ every;
        return piece == 0 ? 0 : (piece - 1) * bits + min(bits, (second - piece * every) * line);
      }

      final averages = <double?>[];
      for (var second = 1; second <= 120; second++) {
        // Looks and pieces do not keep in step.
        final bits = receivedBy(second + 0.3) - receivedBy(second - 0.7);
        await ctx.look(bytes: (bits * 1000000 / 8).round());
        averages.add(switch (ctx.last.averageIncoming) {
          final int bits => bits / 1000000,
          null => null,
        });
      }
      return averages;
    }

    for (final pieceLength in [2.0, 3.0, 3.1, 4.8, 5.0, 6.0, 8.0, 10.0]) {
      test('on average is what the video needs, with pieces of $pieceLength s', () async {
        final ctx = _Context();
        await ctx.start();

        final averages = await follow(ctx, every: pieceLength, bits: 20 * pieceLength);

        expect(averages.skip(30), everyElement(closeTo(20, 1.5)));
        expect(averages.skipWhile((average) => average == null), everyElement(isNotNull));
      });
    }

    test('on average stays put when a slow channel brings a piece now and then', () async {
      final ctx = _Context();
      await ctx.start();

      final averages = await follow(ctx, every: 24, bits: 120);

      expect(averages.skip(50), everyElement(closeTo(5, 0.3)));
    });

    test(
      'on average forgets that a line stopped now and then, no later than when it would have stopped again',
      () async {
        final ctx = _Context();
        await ctx.start();
        for (final bytes in [2500000, 0, 2500000, 0]) {
          await ctx.lookFor(10, bytes: bytes);
        }

        await ctx.lookFor(22, bytes: 2500000);

        expect(ctx.last.averageIncoming, 20000000);
      },
    );

    test('is not known for the time in which nobody looked', () async {
      final ctx = _Context();
      await ctx.start();
      await ctx.lookFor(20, bytes: 2500000);
      ctx.now = ctx.now.add(const Duration(seconds: 30));
      ctx.arrival = Arrival(received: ctx.arrival.received! + 50000000);

      await ctx.look(bytes: 0);
      expect((ctx.last.incoming, ctx.last.averageIncoming), (null, null));
      await ctx.lookFor(shortestIncomingSpan.inSeconds, bytes: 0);

      expect((ctx.last.incoming, ctx.last.averageIncoming), (0, 0));
    });

    test('on average falls to nothing once nothing comes', () async {
      final ctx = _Context();
      await ctx.start();
      await ctx.lookFor(20, bytes: 2500000);

      await ctx.lookFor(6, bytes: 0);
      expect(ctx.last.averageIncoming, 10000000);
      await ctx.lookFor(6, bytes: 0);

      expect(ctx.last.averageIncoming, 0);
    });
  });

  group('behindLive', () {
    for (final pieceLength in [2.0, 3.0, 3.2, 4.8, 10.0]) {
      test('stays put for a healthy channel with pieces of $pieceLength s', () async {
        final ctx = _Context(pieceLength: pieceLength);
        await ctx.start();
        await ctx.lookFor(90);

        final behind = [...ctx.behind]..sort();
        expect(behind.last - behind.first, lessThan(0.1));
      });
    }

    for (final start in [1.2, 3.2, 5.2]) {
      test('never drops for a healthy channel whose pieces come unevenly, looked at from $start s on', () async {
        // As a real server cut a channel: pieces of 4 and 2 s in turn, each a bit early or late. A look takes a
        // moment, so that now and then the list is read just before a piece that is just late.
        const late = [0.0, -0.1, -0.3, 0.1, -0.2, 0.2, 0.0, -0.1, 0.3];
        const step = Duration(milliseconds: 1010);
        final ctx = _Context();
        await ctx.start();
        final before = ctx.relay.seconds;
        for (var i = 1; i <= 100; i++) {
          final seconds = start + i * step.inMilliseconds / 1000;
          ctx.relay.seconds = [
            ...before,
            for (var piece = 0; piece < 40; piece++)
              if (piece ~/ 2 * 6 + (piece.isEven ? 4 : 6) + late[piece % late.length] <= seconds) piece.isEven ? 4 : 2,
          ];
          ctx.now = ctx.now.add(step);
          ctx.player.current.position += step;
          await ctx.measure();
        }

        final behind = [...ctx.behind];
        final drops = [for (var i = 1; i < behind.length; i++) behind[i - 1] - behind[i]];
        expect(drops, everyElement(lessThan(0.5)));
      });
    }

    test('stays put for a healthy channel that brings several pieces at once', () async {
      final ctx = _Context();
      await ctx.start();
      ctx.player.current.position = Duration.zero;
      for (var second = 1; second <= 70; second++) {
        await ctx.look(comesIn: second % 9 == 0 ? 9 : 0);
      }

      // The first time, nobody can know that it always does.
      expect(ctx.behind.skip(12).toSet(), {15});
    });

    for (final pieceLength in [3.0, 6.0, 10.0]) {
      test('shrinks down to nothing with a channel that stops, with pieces of $pieceLength s', () async {
        final ctx = _Context(pieceLength: pieceLength);
        await ctx.start();
        await ctx.lookFor(60);
        final healthy = ctx.behind.last;

        // Until a piece is late, nobody can know.
        await ctx.lookFor(pieceLength.round() + 5, comesIn: 0);
        expect(ctx.behind.last, lessThanOrEqualTo(healthy - pieceLength));
        expect(ctx.behind.last, ctx.left);
        await ctx.lookFor(20, comesIn: 0);

        expect((ctx.behind.last, ctx.left), (0, 0));
      });
    }

    for (final (pieceLength, speed) in [(3.0, 0.25), (6.0, 0.25), (6.0, 0.8), (10.0, 0.25)]) {
      test(
        'is nothing whenever a channel at $speed of its speed has nothing left, with pieces of $pieceLength s',
        () async {
          final ctx = _Context(pieceLength: pieceLength);
          await ctx.start();
          await ctx.lookFor(60);
          await ctx.lookFor(120, comesIn: speed);

          final behind = <double>[];
          for (var i = 0; i < 60; i++) {
            await ctx.look(comesIn: speed);
            if (ctx.left == 0) {
              behind.add(ctx.behind.last);
            }
          }
          expect(behind, isNotEmpty);
          expect(behind, everyElement(0));
        },
      );
    }

    test('shrinks steadily with a channel that comes in at half its speed', () async {
      final ctx = _Context(pieceLength: 1);
      ctx.relay.seconds = List.filled(60, 1);
      await ctx.start();
      await ctx.lookFor(40, comesIn: 0.5);

      // It takes a moment until a piece counts as late.
      expect(ctx.behind.last, closeTo(ctx.behind.first - 20, 3));
    });

    test('grows while the picture is paused', () async {
      final ctx = _Context();
      await ctx.start();
      await ctx.lookFor(10);
      final before = ctx.behind.last;

      for (var i = 0; i < 10; i++) {
        ctx.player.current.position -= liveStatsRefresh;
        await ctx.look();
      }

      expect(ctx.behind.last, closeTo(before + 10, 1));
    });

    test('is unknown once the server has not answered for a while', () async {
      final ctx = _Context();
      await ctx.start();
      await ctx.lookFor(5);
      ctx.relay.isDown = true;

      await ctx.lookFor(growingListLifetime.inSeconds - 2);
      expect(ctx.last.behindLive, isNotNull);
      await ctx.lookFor(4);

      expect(ctx.last.behindLive, isNull);
    });

    test('carries on when the clock of the device is put back', () async {
      final ctx = _Context();
      await ctx.start();
      await ctx.lookFor(60);
      final before = ctx.behind.last;

      ctx.now = ctx.now.subtract(const Duration(hours: 1));
      await ctx.look();
      expect(ctx.last.behindLive, isNull);
      await ctx.lookFor(30);
      expect(ctx.behind, everyElement(closeTo(before, 3)));
      await ctx.lookFor(20, comesIn: 0);

      expect(ctx.behind.last, 0);
    });

    test('is unknown once nothing more will come', () async {
      final ctx = _Context()..relay.isComplete = true;
      await ctx.start();

      await ctx.look();

      expect(ctx.last.behindLive, isNull);
    });
  });

  group('buffered', () {
    const pieceBytes = 1000000;

    /// Every third second, a piece comes in.
    Future<void> watch(_Context ctx, {Duration? buffered}) async {
      ctx.relay.sizes.addAll({for (var i = 0; i < 10; i++) 'x$i.ts': pieceBytes});
      await ctx.start();
      ctx.arrival = Arrival(received: 0, buffered: buffered);
      for (var second = 1; second <= 12; second++) {
        await ctx.look(bytes: second % 3 == 0 ? pieceBytes : 0);
      }
    }

    test('is worked out for a player that does not say it', () async {
      final ctx = _Context(piecesAhead: 6);
      await watch(ctx);

      expect(ctx.last.buffered!.inMilliseconds, closeTo(8000, 200));
    });

    test('is what the player says, if it does', () async {
      final ctx = _Context(piecesAhead: 6);
      await watch(ctx, buffered: const Duration(seconds: 8));

      expect(ctx.last.buffered, const Duration(seconds: 8));
    });

    test('is unknown when nobody knows how the player loads', () async {
      final ctx = _Context();
      await watch(ctx);

      expect(ctx.last.buffered, isNull);
    });

    test('is worked out for a whole file from what waits in the connection', () async {
      final ctx = _Context();
      final film = playback.FakeSession(Uri.parse('http://server/film.mkv'), ctx.player);
      ctx.view = (
        videoId: 'm1',
        session: film,
        jumps: 0,
        finished: (bitrate: 32000000, length: const Duration(hours: 2), speed: 1, isWhole: true),
      );
      Future<void> pass({required int bytes, required int waiting}) async {
        ctx.now = ctx.now.add(liveStatsRefresh);
        film
          ..position += liveStatsRefresh
          ..arrival = Arrival(
            received: (film.arrival.received ?? 0) + (bytes * lineOverhead).round(),
            waiting: waiting,
          );
        await ctx.measure();
      }

      await pass(bytes: 0, waiting: 2000000);
      await pass(bytes: 4000000, waiting: 2000000);
      expect(ctx.last.buffered!.inMilliseconds, 16500);

      await pass(bytes: 2000000, waiting: 0);
      expect(ctx.last.buffered!.inMilliseconds, closeTo(16000, 1));

      for (var second = 0; second < 12; second++) {
        await pass(bytes: 0, waiting: 0);
      }
      expect(ctx.last.buffered!.inMilliseconds, closeTo(4000, 1));
      ctx.isStalled = true;
      await pass(bytes: 0, waiting: 0);
      expect(ctx.last.buffered, Duration.zero);
    });

    test('is unknown while the player is on its way to another place', () async {
      final ctx = _Context(piecesAhead: 6);
      await watch(ctx);

      ctx.view = (videoId: 'c1', session: ctx.session, jumps: null, finished: null);
      await ctx.look(bytes: 0);

      expect(ctx.last.buffered, isNull);
    });
  });

  group('bitrate', () {
    test('is what the newest pieces weigh for their length', () async {
      final ctx = _Context();
      ctx.relay.sizes.addAll({'x3.ts': 6000000, 'x4.ts': 9000000});
      await ctx.start();
      expect(ctx.last.bitrate, isNull);

      await ctx.look();
      expect(ctx.last.bitrate, isNull);
      await ctx.look();
      expect(ctx.last.bitrate, 24000000);
      await ctx.lookFor(2);

      expect(ctx.last.bitrate, 20000000);
    });

    test('asks once about each piece, the newest first and one per look', () async {
      final ctx = _Context();
      await ctx.start();
      await ctx.lookFor(11);

      expect(ctx.relay.weighed.take(2), ['x4.ts', 'x3.ts']);
      expect(ctx.relay.weighed.toSet(), {for (var i = 0; i < ctx.relay.seconds.length; i++) 'x$i.ts'});
      expect(ctx.relay.weighed, hasLength(ctx.relay.seconds.length));
    });

    test('forgets what is older than half a minute', () async {
      final ctx = _Context();
      ctx.relay.sizes.addAll({for (var i = 0; i < 5; i++) 'x$i.ts': 60000000});
      ctx.relay.sizes.addAll({for (var i = 5; i < 40; i++) 'x$i.ts': 3000000});
      await ctx.start();

      await ctx.lookFor(60);

      expect(ctx.last.bitrate, 8000000);
    });

    test('does not hold up the looks when the answer takes long', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = _Context();
        ctx.relay.holdSizes = Completer();
        await ctx.start();

        for (var i = 0; i < 5; i++) {
          await timers.elapse(liveStatsRefresh);
          await ctx.look();
        }

        expect(ctx.sut.samples.value, hasLength(6));
        expect(ctx.relay.weighed, hasLength(1));
      });
    });
  });

  group('while playing', () {
    const growing = {
      'PlaySessionId': 'session1',
      'MediaSources': [
        {'Id': 'live1', 'IsInfiniteStream': true, 'TranscodingUrl': '/videos/item1/master.m3u8?ApiKey=token'},
      ],
    };
    final channel = BaseItemDto(const {
      'Id': 'item1',
      'Type': 'TvChannel',
      'MediaType': 'Video',
      'MediaSources': [
        {'Id': 'item1', 'Type': 'Placeholder'},
      ],
    });

    Future<void> look(
      playback.TestContext ctx, {
      int received = 0,
      int? waiting,
      Duration? buffered,
      Duration? made,
    }) async {
      ctx.player.current.arrival = Arrival(received: received, waiting: waiting, buffered: buffered);
      await ctx.advance(liveStatsRefresh);
      await ctx.sut.liveStats.measure(made: made);
      await ctx.settle();
    }

    test('tells how a channel comes in, and not what came with a jump', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = playback.TestContext(playbackInfo: growing, relay: FakeRelay()..seconds = List.filled(40, 3));
        await ctx.sut.start(channel);
        await look(ctx);
        await look(ctx, received: 1000000);
        unawaited(ctx.sut.seekTo(const Duration(seconds: 60)));
        await look(ctx, received: 2000000);
        ctx.now = ctx.now.add(growingSeekRest);
        await timers.elapse(growingSeekRest);
        await look(ctx, received: 3000000);
        await look(ctx, received: 5000000);

        final samples = ctx.sut.liveStats.samples.value;
        expect(samples.map((look) => look.incoming), [null, 8000000, null, null, 16000000]);
        expect(samples.last.behindLive, isNotNull);
      });
    });

    test('tells what the player knows where a channel cannot be wound back', () async {
      final ctx = playback.TestContext(playbackInfo: growing);
      await ctx.sut.start(channel);
      await look(ctx);

      await look(ctx, received: 1000000);

      final last = ctx.sut.liveStats.samples.value.last;
      expect((last.incoming, last.behindLive, last.bitrate), (8000000, null, null));
    });

    test('tells how a film comes in, and what the player has of it', () async {
      final ctx = playback.TestContext();
      await ctx.sut.start(ctx.item);
      await look(ctx);

      await look(ctx, received: 1000000, buffered: const Duration(seconds: 21));

      final last = ctx.sut.liveStats.samples.value.last;
      expect((last.incoming, last.buffered), (8000000, const Duration(seconds: 21)));
      expect((last.behindLive, last.bitrate), (null, null));
    });

    for (final (name, isDirect, received, expected) in [
      ('a film that plays as it is', true, [0, 2500000], const Duration(milliseconds: 26800)),
      ('a film that the server makes on the way', false, [0, 0, 0], null),
    ]) {
      test('works out what the player has of $name', () async {
        final ctx = playback.TestContext(
          isDirect: isDirect,
          capabilities: _roomyCapabilities,
          video: isDirect ? const {'Codec': 'h264'} : const {'Codec': 'vp6'},
        );
        await ctx.sut.start(ctx.item);

        for (final bytes in received) {
          await look(ctx, received: bytes, waiting: 3000000);
        }

        expect(ctx.sut.liveStats.samples.value.last.buffered, expected);
      });
    }

    test('knows how fast a film is played, and that not every film has a bitrate', () async {
      Future<Duration?> play({required int? bitrate, required double speed}) async {
        final ctx = playback.TestContext(
          capabilities: _roomyCapabilities,
          video: const {'Codec': 'h264'},
          bitrate: bitrate,
        );
        await ctx.sut.start(ctx.item);
        await ctx.sut.setSpeed(speed);
        for (var second = 0; second < 5; second++) {
          await look(ctx, received: second * 6000000, waiting: 3000000);
        }
        return ctx.sut.liveStats.samples.value.last.buffered;
      }

      // More than twice what it needs: at the usual speed the player did not get to it yet.
      expect(await play(bitrate: 20000000, speed: 1), isNull);
      expect(await play(bitrate: 20000000, speed: 2), greaterThan(const Duration(seconds: 20)));
      expect(await play(bitrate: 0, speed: 1), isNull);
    });

    test('notes how a film comes in all the time, for whoever looks later', () async {
      final ctx = playback.TestContext();
      await ctx.sut.start(ctx.item);

      for (var second = 0; second < 5; second++) {
        ctx.player.current.arrival = Arrival(
          received: second * 1000000,
          buffered: Duration(seconds: 10 + second),
        );
        await ctx.advance(liveStatsRefresh);
      }

      final samples = ctx.sut.liveStats.samples.value;
      expect(samples.map((look) => look.buffered?.inSeconds), [10, 11, 12, 13, 14]);
      expect(samples.map((look) => look.incoming), [null, 8000000, 8000000, 8000000, 8000000]);
    });

    test('sees a film fill up while the viewer pauses to let it load', () async {
      final ctx = playback.TestContext(capabilities: _roomyCapabilities, video: const {'Codec': 'h264'});
      await ctx.sut.start(ctx.item);
      Future<Duration?> pass(int seconds, {required int waiting, int bytes = 0}) async {
        for (var second = 0; second < seconds; second++) {
          final received = ctx.player.current.arrival.received ?? 0;
          ctx.player.current.arrival = Arrival(received: received + bytes, waiting: waiting);
          await ctx.advance(liveStatsRefresh, isMoving: false);
        }
        return ctx.sut.liveStats.samples.value.last.buffered;
      }

      expect(await pass(5, waiting: 0), Duration.zero);
      await ctx.sut.pause();
      expect(await pass(20, waiting: 0, bytes: 2500000), greaterThan(restartBuffer * 2));

      await ctx.advance(liveStatsRefresh ~/ 2, isMoving: false);
      await ctx.sut.play();
      for (var tick = 0; tick < 6; tick++) {
        await ctx.advance(liveStatsRefresh ~/ 2, isMoving: tick > 0);
        expect(ctx.sut.liveStats.samples.value.last.buffered, greaterThan(restartBuffer * 2));
      }
    });

    test('asks again for the pieces of a video when the line was gone', () async {
      final relay = FakeRelay()
        ..seconds = List.filled(600, 3)
        ..isDown = true;
      final ctx = playback.TestContext(
        isDirect: false,
        capabilities: _roomyCapabilities,
        video: const {'Codec': 'vp6'},
        relay: relay,
      );
      await ctx.sut.start(ctx.item);
      Future<void> pass(int seconds) async {
        for (var second = 0; second < seconds; second++) {
          await look(ctx, received: second * 1000000, made: const Duration(minutes: 30));
        }
      }

      await pass(pieceListRest.inSeconds);
      expect(relay.reads, hasLength(1));
      relay.isDown = false;
      await pass(pieceListRest.inSeconds * 2);

      expect(relay.reads, ['master.m3u8', 'master.m3u8', 'live.m3u8']);
      await ctx.sut.seekTo(const Duration(seconds: 10));
      expect(ctx.player.current.log, contains('seek 9'));
    });

    test('asks nothing of the server about a film', () async {
      final relay = FakeRelay();
      final ctx = playback.TestContext(relay: relay);
      await ctx.sut.start(ctx.item);

      await look(ctx);
      await look(ctx, received: 1000000);

      expect([...relay.reads, ...relay.weighed], isEmpty);
    });

    test('asks nothing of the server unless someone looks', () async {
      final relay = FakeRelay()..seconds = List.filled(40, 3);
      final ctx = playback.TestContext(playbackInfo: growing, relay: relay);
      await ctx.sut.start(channel);
      for (var i = 0; i < 30; i++) {
        await ctx.advance(liveStatsRefresh);
      }

      // The address leads to the list, which is read to see whether there is anything, and then every ten seconds.
      expect(relay.reads.where((name) => name != 'master.m3u8').length, lessThanOrEqualTo(5));
      expect(relay.weighed, isEmpty);
    });
  });
}

/// The player that comes after another one.
class _OtherSession extends playback.FakeSession {
  _OtherSession(_Context ctx) : super(Uri.parse('http://server/x.m3u8'), ctx.player) {
    ctx.player.sessions.add(this);
  }
}

class _GoneSession extends playback.FakeSession {
  _GoneSession() : super(Uri.parse('http://server/x.m3u8'), playback.FakePlayer());

  @override
  Future<Duration> getPosition() => throw const PlayerException('Closed');

  @override
  Future<Arrival> getArrival() => throw const PlayerException('Closed');
}

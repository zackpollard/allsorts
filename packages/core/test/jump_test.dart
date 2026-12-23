import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'growing_session_test.dart' show FakeRelay;
import 'playback_test.dart' show FakeSession, TestContext;

const _minute = Duration(minutes: 1);
const _moment = Duration(milliseconds: 500);

void main() {
  group('a jump in the original file', () {
    /// Has played a minute.
    Future<TestContext> play({
      bool canConvert = true,
      String container = 'mkv',
      String codec = 'h264',
      UserPolicy? policy,
    }) async {
      final ctx = TestContext(canConvert: canConvert, container: container, video: {'Codec': codec}, policy: policy);
      await ctx.sut.start(ctx.item);
      await ctx.advance(_minute);
      return ctx;
    }

    /// What the server was asked for before each player.
    List<Delivery> findAsked(TestContext ctx) => [
      for (final question in ctx.bodies('/Items/item1/PlaybackInfo'))
        switch (question) {
          {'EnableDirectPlay': true} => Delivery.original,
          {'AllowVideoStreamCopy': true} => Delivery.repackaged,
          _ => Delivery.converted,
        },
    ];

    void expectRepackaged(TestContext ctx, {required Duration at}) {
      expect(ctx.player.sessions, hasLength(2));
      expect(ctx.player.current.isConverted, isTrue);
      expect(ctx.player.current.log, at > Duration.zero ? contains('seek ${at.inSeconds}') : isNot(contains('seek')));
      expect(ctx.sut.position.value, at);
      expect(ctx.bodies('/Items/item1/PlaybackInfo').last, containsPair('AllowVideoStreamCopy', true));
      expect(ctx.notices, [PlaybackNotice.deliveryChanged]);
    }

    test('that the player refuses is made in a repackaged one', () async {
      final ctx = await play();
      ctx.player.current.canSeek = false;

      await ctx.sut.seekTo(_minute * 10);

      expectRepackaged(ctx, at: _minute * 10);
    });

    test('that the player refuses is made in a converted one when the server cannot copy the picture', () async {
      final ctx = await play(codec: 'mpeg2video');
      ctx.player.current.canSeek = false;

      await ctx.sut.seekTo(_minute * 10);

      expectRepackaged(ctx, at: _minute * 10);
    });

    test('that the player refuses is not made when the server may not help', () async {
      final ctx = await play(canConvert: false);
      ctx.player.current.canSeek = false;

      await ctx.sut.seekTo(_minute * 10);
      await ctx.settle();

      expect(ctx.sut.position.value, _minute);
      expect(ctx.player.sessions, hasLength(1));
    });

    for (final (name, target) in [('ahead', _minute * 10), ('back', Duration.zero)]) {
      test('$name that goes nowhere is made in a repackaged one', () async {
        final ctx = await play();
        ctx.player.current.isIgnoringSeeks = true;
        await ctx.sut.seekTo(target);

        await ctx.advance(_moment);
        expect(ctx.player.sessions, hasLength(1), reason: 'the player may be wrong for a moment');
        expect(ctx.sut.position.value, target);
        await ctx.advance(_moment);

        expectRepackaged(ctx, at: target);
      });
    }

    test('that lands where it should is left alone', () async {
      final ctx = await play();
      await ctx.sut.seekTo(_minute * 10);

      for (var tick = 0; tick < 5; tick++) {
        await ctx.advance(_moment);
      }

      expect(ctx.player.sessions, hasLength(1));
      expect(ctx.sut.position.value, _minute * 10 + _moment * 5);
    });

    test('to where someone stopped goes to a repackaged one too when it goes nowhere', () async {
      final ctx = TestContext()..player.isIgnoringSeeks = true;
      await ctx.sut.start(ctx.item, from: _minute * 10);
      ctx.player.isIgnoringSeeks = false;

      await ctx.advance(_moment);
      await ctx.advance(_moment);

      expectRepackaged(ctx, at: _minute * 10);
    });

    for (final (name, first, then) in [
      ('back again', const Duration(seconds: 50), const Duration(seconds: 40)),
      ('to the start', const Duration(seconds: 50), Duration.zero),
      ('back from further ahead', _minute * 10, _minute * 9),
      ('ahead', const Duration(seconds: 50), _minute * 10),
    ]) {
      test('that hangs is made to where someone went meanwhile: $name', () async {
        final ctx = await play();
        ctx.player.current.holdSeek = Completer();
        unawaited(ctx.sut.seekTo(first));
        await ctx.settle();
        unawaited(ctx.sut.seekTo(then));
        await ctx.settle();

        await ctx.advance(seekLimit, isMoving: false);

        expect(ctx.player.sessions, hasLength(2));
        expect(ctx.sut.position.value, then);
        expect(
          ctx.player.current.log,
          then > Duration.zero ? contains('seek ${then.inSeconds}') : isNot(contains('seek')),
        );
      });
    }

    test('that hangs twice is made in a repackaged one', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = await play();
        ctx.player.current.holdSeek = Completer();
        ctx.player.stuckSeeks = 1;
        unawaited(ctx.sut.seekTo(_minute * 10));

        unawaited(ctx.advance(seekLimit, isMoving: false));
        await ctx.settle();
        expect(ctx.player.sessions, hasLength(2));
        expect(ctx.player.current.isConverted, isFalse);
        await timers.elapse(seekLimit);

        expect(ctx.phase, PlaybackPhase.playing);
        expect(ctx.player.sessions, hasLength(3));
        expect(ctx.player.current.isConverted, isTrue);
        expect(ctx.player.current.log, contains('seek 600'));
      });
    });

    group('that takes too long', () {
      Future<TestContext> wait({
        required String container,
        String codec = 'h264',
        bool canConvert = true,
        bool isServerAway = false,
        UserPolicy? policy,
        Duration limit = seekLimit,
      }) async {
        final ctx = await play(container: container, codec: codec, canConvert: canConvert, policy: policy);
        ctx.player.current.holdSeek = Completer();
        unawaited(ctx.sut.seekTo(_minute * 10));
        if (isServerAway) {
          ctx.server.answers['POST /Items/item1/PlaybackInfo'] = const ServerUnreachable('');
        }
        await ctx.advance(limit, isMoving: false);
        return ctx;
      }

      for (final container in ['ts', 'mpegts', 'mpeg']) {
        test('in a $container file, which has no index, is made in a repackaged one', () async {
          final ctx = await wait(container: container, limit: lostLimit);

          expectRepackaged(ctx, at: _minute * 10);
        });
      }

      for (final (name, container, codec, canConvert) in [
        ('has an index', 'mov,mp4', 'h264', true),
        ('is all there is', 'ts', 'h264', false),
        ('has a picture in MPEG-2, which the server cannot copy', 'ts', 'mpeg2video', true),
        ('has a picture in MPEG-1, which the server cannot copy', 'mpeg', 'mpeg1video', true),
        ('has a picture in VC-1, which the server cannot copy', 'm2ts', 'vc1', true),
      ]) {
        test('is made again in the same file when that $name', () async {
          final ctx = await wait(container: container, codec: codec, canConvert: canConvert);

          expect(ctx.player.sessions, hasLength(2));
          expect(ctx.player.current.isConverted, isFalse);
          expect(ctx.player.current.log, contains('seek 600'));
        });
      }

      for (final right in [
        'EnablePlaybackRemuxing',
        'EnableVideoPlaybackTranscoding',
        'EnableAudioPlaybackTranscoding',
      ]) {
        test('is made again in the same file without the right $right', () async {
          final ctx = await wait(container: 'ts', policy: UserPolicy({right: false}));

          expect(ctx.player.sessions, hasLength(2));
          expect(ctx.player.current.isConverted, isFalse);
        });
      }

      test('is made again in the same file when someone insisted on one that the server would convert', () async {
        final ctx = TestContext(isDirect: false, container: 'ts');
        await ctx.sut.start(ctx.item);
        await ctx.sut.selectDelivery(Delivery.original);
        await ctx.advance(_minute);
        ctx.player.current.holdSeek = Completer();
        unawaited(ctx.sut.seekTo(_minute * 10));

        await ctx.advance(seekLimit, isMoving: false);

        expect(ctx.player.sessions, hasLength(3));
        expect(ctx.sut.chosenDelivery, Delivery.original);
        expect(ctx.notices, isEmpty);
      });

      test('says nothing of another stream when the server is gone', () async {
        final ctx = await wait(container: 'ts', isServerAway: true);

        expect(ctx.sut.state.value.problem, PlaybackProblem.serverUnreachable);
        expect(ctx.notices, isEmpty);
      });

      test('is made in a repackaged one also on the way through a file that someone chose', () async {
        final timers = HeldTimers();
        await timers.run(() async {
          final ctx = TestContext(container: 'ts');
          await ctx.sut.start(ctx.item);
          await ctx.advance(_minute);
          ctx.player.stuckSeeks = 1;
          unawaited(ctx.sut.selectDelivery(Delivery.original));
          await ctx.settle();
          expect(ctx.player.current.isConverted, isFalse);

          await timers.elapse(lostLimit);
          expect(ctx.player.current.isConverted, isFalse);
          await timers.elapse(seekLimit - lostLimit);

          expect(ctx.player.current.isConverted, isTrue);
          expect(ctx.player.current.log, contains('seek 60'));
        });
      });
    });

    group('in an FLV file, which a player reads from the beginning up to there,', () {
      test('is made in a repackaged one at once', () async {
        final ctx = await play(container: 'flv');

        await ctx.sut.seekTo(_minute * 10);

        expect(ctx.player.sessions.first.log, isNot(contains('seek 600')));
        expect(ctx.player.sessions, hasLength(2));
        expect(ctx.player.current.isConverted, isTrue);
        expect(ctx.player.current.log, contains('seek 600'));
        expect(ctx.phase, PlaybackPhase.playing);
        expect(ctx.notices, isEmpty);
      });

      test('ends where someone went last', () async {
        final ctx = await play(container: 'flv');

        await [ctx.sut.seekTo(_minute * 2), ctx.sut.seekTo(_minute * 3), ctx.sut.seekTo(_minute * 4)].wait;
        await ctx.settle();

        expect(ctx.player.sessions, hasLength(2));
        expect(ctx.sut.position.value, _minute * 4);
        expect(ctx.player.current.log.lastWhere((line) => line.startsWith('seek')), 'seek 240');
      });

      test('stays paused when it was', () async {
        final ctx = await play(container: 'flv');
        await ctx.sut.pause();

        await ctx.sut.seekTo(_minute * 10);

        expect(ctx.player.current.isConverted, isTrue);
        expect(ctx.phase, PlaybackPhase.paused);
      });

      test('is made in the file itself when someone chose that', () async {
        final ctx = await play(container: 'flv');
        await ctx.sut.selectDelivery(Delivery.original);

        await ctx.sut.seekTo(_minute * 10);

        expect(ctx.player.current.isConverted, isFalse);
        expect(ctx.player.current.log, contains('seek 600'));
      });

      test('is made in the file itself when the server cannot copy the picture', () async {
        final ctx = await play(container: 'flv', codec: 'vp6f');

        await ctx.sut.seekTo(_minute * 10);

        expect(ctx.player.sessions.single.log, contains('seek 600'));
      });
    });

    group('in a file without an index of which nothing plays that the server makes', () {
      TestContext newContext(String container) {
        final ctx = TestContext(container: container);
        ctx.player.onOpen = (session) => ctx.player.failures.add(session.isConverted ? 'no' : null);
        return ctx;
      }

      test('is made in the file after all when it goes on in the middle', () async {
        final ctx = newContext('ts');

        await ctx.sut.start(ctx.item, from: _minute);
        await ctx.settle();

        expect(ctx.phase, PlaybackPhase.playing);
        expect(ctx.player.sessions.map((session) => session.isConverted), [true, false]);
        expect(ctx.player.current.log, contains('seek 60'));
      });

      test('is made in the file after all when it is the first one in an FLV file, and so are the next', () async {
        final ctx = newContext('flv');
        await ctx.sut.start(ctx.item);
        await ctx.advance(_minute);

        await ctx.sut.seekTo(_minute * 10);
        await ctx.settle();
        await ctx.sut.seekTo(_minute * 20);

        expect(ctx.phase, PlaybackPhase.playing);
        expect(ctx.player.sessions.map((session) => session.isConverted), [false, true, false]);
        expect(ctx.player.current.log, containsAllInOrder(['seek 600', 'seek 1200']));
      });

      test('is made in the file after all when the server has no stream to offer', () async {
        final ctx = TestContext(container: 'ts');
        final source = ctx.item.mediaSources.single.json;
        ctx.server.answers['POST /Items/item1/PlaybackInfo'] = (ApiRequest request) => {
          'PlaySessionId': 'session1',
          'MediaSources': [
            {...source, if (request.body case {'EnableDirectPlay': false}) 'TranscodingUrl': null},
          ],
        };

        await ctx.sut.start(ctx.item, from: _minute);
        await ctx.settle();

        expect(ctx.phase, PlaybackPhase.playing);
        expect(ctx.player.sessions.single.isConverted, isFalse);
      });

      test('ends as any other when the file does not play either', () async {
        final ctx = TestContext(container: 'ts');
        ctx.player.onOpen = (_) => ctx.player.failures.add('no');

        await ctx.sut.start(ctx.item, from: _minute);
        await ctx.settle();

        expect(ctx.phase, PlaybackPhase.failed);
        expect(findAsked(ctx), [Delivery.original, Delivery.repackaged, Delivery.original, Delivery.converted]);
      });

      for (final (name, error) in [
        ('refuses to make one', const RequestRejected(500, '')),
        ('takes too long to make one', TimeoutException('')),
      ]) {
        test('is made in the file after all when the server $name', () async {
          final ctx = TestContext(container: 'flv');
          final answer = {
            'PlaySessionId': 'session1',
            'MediaSources': [ctx.item.mediaSources.single.json],
          };
          ctx.server.answers['POST /Items/item1/PlaybackInfo'] = (ApiRequest request) =>
              (request.body! as Map<String, Object?>)['EnableDirectPlay'] == false ? throw error : answer;
          await ctx.sut.start(ctx.item);
          await ctx.advance(_minute);

          await ctx.sut.seekTo(_minute * 10);
          await ctx.settle();

          expect(ctx.phase, PlaybackPhase.playing);
          expect(ctx.player.current.log, contains('seek 600'));
        });
      }

      test('is made in the file after all when the picture never moves on a good line', () async {
        final ctx = TestContext(container: 'ts');
        await ctx.sut.start(ctx.item, from: _minute);
        ctx.player.current.arrival = (received: 0, buffered: null);
        await ctx.advance(const Duration(seconds: 1), isMoving: false);

        ctx.player.current.arrival = (received: 100000000, buffered: null);
        await ctx.advance(stallLimit, isMoving: false);

        expect(ctx.player.current.isConverted, isFalse);
        expect(ctx.notices, isEmpty);
      });

      test('has the quality lowered when the picture never moves on a slow line', () async {
        final ctx = TestContext(container: 'ts');
        await ctx.sut.start(ctx.item, from: _minute);
        for (var second = 0; second <= stallLimit.inSeconds; second++) {
          ctx.player.current.arrival = (received: second * 100000, buffered: null);
          await ctx.advance(const Duration(seconds: 1), isMoving: false);
        }

        expect(ctx.player.current.isConverted, isTrue);
        expect(ctx.notices, [PlaybackNotice.qualityLowered]);
      });

      test('is made in the file after all when it takes too long in the other, and then has time', () async {
        final timers = HeldTimers();
        await timers.run(() async {
          final ctx = TestContext(container: 'ts');
          ctx.player.onOpen = (session) => session.holdSeek = Completer();
          unawaited(ctx.sut.start(ctx.item, from: _minute));
          await ctx.settle();

          await timers.elapse(convertedSeekLimit);
          expect(ctx.player.sessions.map((session) => session.isConverted), [true, false]);

          await timers.elapse(convertedSeekLimit - const Duration(seconds: 1));
          ctx.player.current.holdSeek!.complete();
          await ctx.settle();
          expect(ctx.phase, PlaybackPhase.playing);
          expect(ctx.player.sessions, hasLength(2));
        });
      });

      test('has the video converted after a jump that already took too long in the file', () async {
        final ctx = await play(container: 'ts');
        ctx.player.current.holdSeek = Completer();
        ctx.player.onOpen = (_) => ctx.player.failures.add(findAsked(ctx).last == Delivery.repackaged ? 'no' : null);
        unawaited(ctx.sut.seekTo(_minute * 10));

        await ctx.advance(lostLimit, isMoving: false);
        await ctx.settle();

        expect(ctx.phase, PlaybackPhase.playing);
        expect(findAsked(ctx), [Delivery.original, Delivery.repackaged, Delivery.converted]);
      });
    });

    group('soon after the beginning of a file without an index', () {
      test('is made in a repackaged one, because it would hold the player for long', () async {
        final ctx = TestContext(container: 'ts');
        await ctx.sut.start(ctx.item);
        await ctx.advance(const Duration(seconds: 1));

        await ctx.sut.seekTo(_minute * 10);

        expect(ctx.player.sessions.first.log, isNot(contains('seek 600')));
        expect(ctx.player.current.isConverted, isTrue);
        expect(ctx.notices, isEmpty);
      });

      test('is made in a repackaged one also while the player is told to play', () async {
        final ctx = TestContext(container: 'ts')..player.holdPlay = Completer();
        final started = ctx.sut.start(ctx.item);
        await ctx.settle();
        expect(ctx.player.current.log, contains('play'));

        unawaited(ctx.sut.seekTo(_minute * 10));
        ctx.player.holdPlay!.complete();
        await started;
        await ctx.settle();

        expect(ctx.player.sessions.first.log, isNot(contains('seek 600')));
        expect(ctx.player.current.isConverted, isTrue);
      });

      test('is made in the file itself once that has played for a while', () async {
        final ctx = TestContext(container: 'ts');
        await ctx.sut.start(ctx.item);
        await ctx.advance(knownAfter);

        await ctx.sut.seekTo(_minute * 10);

        expect(ctx.player.sessions.single.log, contains('seek 600'));
      });
    });

    test('a file without an index that is slow to begin at its beginning is left alone', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = TestContext(container: 'ts')..player.holdPlay = Completer();
        unawaited(ctx.sut.start(ctx.item));
        await ctx.settle();

        await timers.elapse(seekLimit - const Duration(seconds: 1));
        ctx.player.holdPlay!.complete();
        await ctx.settle();

        expect(ctx.player.sessions.single.isConverted, isFalse);
        expect(ctx.phase, PlaybackPhase.playing);
      });
    });

    test('a file without an index that is shorter than it says is not repackaged at its end', () async {
      final ctx = TestContext(container: 'ts', length: _minute * 60);
      await ctx.sut.start(ctx.item);
      await ctx.advance(_minute * 57);

      for (var time = 0; time < 2; time++) {
        ctx.player.current.emit(const PlayerEnded());
        await ctx.settle();
      }

      expect(ctx.phase, PlaybackPhase.ended);
      expect(ctx.player.sessions.map((session) => session.isConverted), [false, false]);
    });

    group('to where someone stopped', () {
      Future<TestContext> goOn({
        String container = 'ts',
        String codec = 'h264',
        Duration from = _minute,
        UserPolicy? policy,
      }) async {
        final ctx = TestContext(container: container, video: {'Codec': codec}, policy: policy);
        await ctx.sut.start(ctx.item, from: from);
        await ctx.settle();
        return ctx;
      }

      for (final container in ['ts', 'mpegts', 'flv']) {
        test('goes to a repackaged one at once in a $container file, which has no index', () async {
          final ctx = await goOn(container: container);

          expect(ctx.phase, PlaybackPhase.playing);
          expect(ctx.player.sessions.single.isConverted, isTrue);
          expect(ctx.player.current.log, contains('seek 60'));
          expect(ctx.notices, isEmpty, reason: 'nothing went wrong, and it looks the same');
        });
      }

      for (final (name, container, codec, from, policy) in [
        ('has an index', 'mov,mp4', 'h264', _minute, null),
        ('has a picture that the server cannot copy', 'ts', 'mpeg2video', _minute, null),
        ('begins at the beginning', 'ts', 'h264', Duration.zero, null),
        (
          'is for someone who may not have videos converted',
          'ts',
          'h264',
          _minute,
          const UserPolicy({'EnableVideoPlaybackTranscoding': false}),
        ),
      ]) {
        test('stays in the original file when that $name', () async {
          final ctx = await goOn(container: container, codec: codec, from: from, policy: policy);

          expect(ctx.player.sessions.single.isConverted, isFalse);
          expect(ctx.server.to('/Items/item1/PlaybackInfo'), hasLength(1));
        });
      }

      for (final container in ['ts', 'flv']) {
        test('goes to a repackaged one in a $container file also when someone jumps while that opens', () async {
          final ctx = TestContext(container: container)..player.holdPrepare = Completer();
          final started = ctx.sut.start(ctx.item);
          await ctx.settle();

          unawaited(ctx.sut.seekTo(_minute * 10));
          ctx.player.holdPrepare!.complete();
          await started;
          await ctx.settle();

          expect(ctx.player.sessions.first.log, isNot(contains('seek 600')));
          expect(ctx.player.current.isConverted, isTrue);
          expect(ctx.sut.position.value, _minute * 10);
        });
      }

      test(
        'stays in the original file when the bitrate of its picture is not known, which the server would convert',
        () async {
          final ctx = TestContext(container: 'ts', video: const {'Codec': 'h264', 'BitRate': null});

          await ctx.sut.start(ctx.item, from: _minute);

          expect(ctx.player.sessions.single.isConverted, isFalse);
        },
      );

      test('goes to the original file when someone chose that', () async {
        final ctx = await goOn();

        await ctx.sut.selectDelivery(Delivery.original);

        expect(ctx.player.current.isConverted, isFalse);
        expect(ctx.sut.chosenDelivery, Delivery.original);
      });
    });

    group('after which the picture stands still', () {
      /// What 15 seconds of this video weigh at 20 Mbit/s.
      const enough = 37500000;

      Future<TestContext> freeze({required int? received, Duration moved = Duration.zero}) async {
        final ctx = await play();
        ctx.player.current.arrival = (received: received == null ? null : 0, buffered: null);
        await ctx.sut.seekTo(_minute * 10);
        if (moved > Duration.zero) {
          await ctx.advance(moved);
        }
        ctx.player.current.arrival = (received: received, buffered: null);
        await ctx.advance(stallLimit, isMoving: false);
        return ctx;
      }

      for (final (name, received) in [('does nothing', 0), ('is fast enough', enough)]) {
        test('is made in a repackaged one when the line $name', () async {
          final ctx = await freeze(received: received);

          expectRepackaged(ctx, at: _minute * 10);
        });
      }

      test('is made in a repackaged one when the picture moved for less time than the jump took', () async {
        final ctx = await play();
        ctx.player.current
          ..arrival = (received: 0, buffered: null)
          ..onSeek = () => ctx.now = ctx.now.add(const Duration(milliseconds: 900));
        await ctx.sut.seekTo(_minute * 10);
        ctx.player.current.position += const Duration(milliseconds: 40);

        await ctx.advance(_moment, isMoving: false);
        await ctx.advance(stallLimit, isMoving: false);

        expect(ctx.player.sessions, hasLength(2));
        expect(ctx.player.current.isConverted, isTrue);
        expect(ctx.notices, [PlaybackNotice.deliveryChanged]);
      });

      for (final (name, received, moved) in [
        ('the line is too slow', enough ~/ 2, Duration.zero),
        ('nobody knows what comes in', null, Duration.zero),
        ('the picture had moved in between', enough * 2, landedAfter),
      ]) {
        test('leads to a lower quality when $name', () async {
          final ctx = await freeze(received: received, moved: moved);

          expect(ctx.notices, [PlaybackNotice.qualityLowered]);
        });
      }
    });
  });

  group('a jump back in a video that comes in pieces of six seconds', () {
    (TestContext, FakeRelay) newContext() {
      final relay = FakeRelay()
        ..seconds = List.filled(200, 6)
        ..isComplete = true;
      return (TestContext(isDirect: false, relay: relay), relay);
    }

    Future<(TestContext, FakeRelay)> play({Duration from = Duration.zero, bool isDown = false}) async {
      final (ctx, relay) = newContext();
      relay.isDown = isDown;
      await ctx.sut.start(ctx.item, from: from);
      await ctx.settle();
      return (ctx, relay);
    }

    test('goes to the start of the piece, because players would begin with the next one', () async {
      final (ctx, relay) = await play();
      await ctx.advance(_minute);
      expect(relay.reads, isEmpty);

      await ctx.sut.seekTo(const Duration(seconds: 50));
      expect(ctx.sut.position.value, const Duration(seconds: 48));
      await ctx.sut.seekTo(const Duration(seconds: 40));

      expect(ctx.player.current.log, containsAllInOrder(['seek 48', 'seek 36']));
      expect(relay.reads, ['master.m3u8', 'live.m3u8']);
    });

    test('is left as it is when it goes ahead, or to the start', () async {
      final (ctx, relay) = await play();
      await ctx.advance(_minute);

      await ctx.sut.seekTo(const Duration(seconds: 100));
      await ctx.sut.seekTo(Duration.zero);

      expect(ctx.player.current.log, containsAllInOrder(['seek 100', 'seek 0']));
      expect(relay.reads, isEmpty);
    });

    test('that hangs begins with a piece again, also when it went ahead', () async {
      final (ctx, _) = await play();
      await ctx.advance(_minute);
      ctx.player.current.holdSeek = Completer();
      unawaited(ctx.sut.seekTo(const Duration(seconds: 100)));
      await ctx.settle();

      await ctx.advance(convertedSeekLimit, isMoving: false);

      expect(ctx.player.sessions, hasLength(2));
      expect(ctx.player.current.log, contains('seek 96'));
    });

    test('goes where it was asked to when nobody knows the pieces', () async {
      final (ctx, _) = await play(isDown: true);
      await ctx.advance(_minute);

      await ctx.sut.seekTo(const Duration(seconds: 50));

      expect(ctx.player.current.log, contains('seek 50'));
      expect(ctx.sut.position.value, const Duration(seconds: 50));
    });

    test('goes to the last of several places, however long the list takes', () async {
      final (ctx, relay) = await play();
      await ctx.advance(_minute);
      relay.holdReads = Completer();
      unawaited(ctx.sut.seekTo(const Duration(seconds: 50)));
      await ctx.settle();
      unawaited(ctx.sut.seekTo(const Duration(seconds: 40)));

      relay.holdReads!.complete();
      await ctx.settle();

      expect(ctx.player.current.log.where((entry) => entry.startsWith('seek')), ['seek 36']);
      expect(ctx.sut.position.value, const Duration(seconds: 36));
    });

    test('goes where it was asked to for a group, which would have to wait otherwise', () async {
      final (ctx, relay) = await play();
      await ctx.advance(_minute);

      await ctx.sut.seekTo(const Duration(seconds: 50), canEndLater: true);

      expect(ctx.player.current.log, contains('seek 50'));
      expect(relay.reads, isEmpty);
    });

    for (final (name, canEndLater, place) in [('', false, 84), (' for a group, which can wait there', true, 86)]) {
      test('goes to $place when it is made while the video begins$name', () async {
        final (ctx, _) = newContext();
        ctx.player.stuckSeeks = 1;
        unawaited(ctx.sut.start(ctx.item, from: const Duration(seconds: 96)));
        await ctx.settle();

        await ctx.sut.seekTo(const Duration(seconds: 86), canEndLater: canEndLater);
        ctx.player.current.holdSeek!.complete();
        await ctx.settle();

        expect(ctx.player.current.log.where((entry) => entry.startsWith('seek')), ['seek 96', 'seek $place']);
        expect(ctx.sut.position.value, Duration(seconds: place));
      });
    }

    test('goes to the start of a piece when it is made before the pieces are known', () async {
      final (ctx, relay) = newContext();
      relay.holdReads = Completer();
      unawaited(ctx.sut.start(ctx.item, from: const Duration(seconds: 96)));
      await ctx.settle();

      await ctx.sut.seekTo(const Duration(seconds: 86));
      relay.holdReads!.complete();
      await ctx.settle();

      expect(ctx.player.current.log.last, 'seek 84');
    });

    test('misses nothing of a video that goes on where someone stopped', () async {
      final (ctx, _) = await play(from: const Duration(seconds: 100));

      expect(ctx.player.current.log.where((entry) => entry.startsWith('seek')), ['seek 96']);
      expect(ctx.sut.position.value, const Duration(seconds: 96));
    });
  });

  group('a jump back in a file whose picture can only start every ten seconds', () {
    Future<TestContext> play({Duration from = Duration.zero}) async {
      final ctx = TestContext()..player.startsEvery = const Duration(seconds: 10);
      await ctx.sut.start(ctx.item, from: from);
      return ctx;
    }

    Future<void> settle(TestContext ctx) async {
      for (var tick = 0; tick < 12; tick++) {
        await ctx.advance(const Duration(milliseconds: 250));
      }
    }

    for (final (asked, landed) in [(32, 30), (31, 30), (39, 40), (12, 10), (4, 0)]) {
      test('to $asked gets to $landed in the end', () async {
        final ctx = await play();
        await ctx.advance(const Duration(seconds: 42));

        await ctx.sut.seekTo(Duration(seconds: asked));
        await settle(ctx);

        expect(ctx.player.current.landings.last.inSeconds, landed);
        expect(ctx.player.sessions, hasLength(1));
      });
    }

    test('gets further back with every press, also when each jump takes nine seconds', () async {
      final ctx = await play();
      await ctx.advance(const Duration(seconds: 42));
      ctx.player.current.onSeek = () => ctx.now = ctx.now.add(const Duration(seconds: 9));

      final places = <int>[];
      for (var press = 0; press < 4; press++) {
        await ctx.sut.seekBy(-const Duration(seconds: 10));
        await settle(ctx);
        places.add(ctx.player.current.landings.last.inSeconds);
      }

      expect(places, [30, 20, 10, 0]);
    });

    test('gets there too when the player shows the wanted place for a while before it moves', () async {
      final ctx = await play();
      await ctx.advance(const Duration(seconds: 42));
      await ctx.sut.seekTo(const Duration(seconds: 32));
      final landing = ctx.player.current.position;

      ctx.player.current.position = const Duration(seconds: 32);
      for (var tick = 0; tick < 16; tick++) {
        await ctx.advance(_moment, isMoving: false);
      }
      ctx.player.current.position = landing;
      await settle(ctx);

      expect(ctx.player.current.landings.map((landing) => landing.inSeconds), [40, 30]);
    });

    test('misses nothing of a video that goes on where someone stopped', () async {
      final ctx = await play(from: const Duration(seconds: 104));

      await settle(ctx);

      expect(ctx.player.current.landings.map((landing) => landing.inSeconds), [110, 100]);
      expect(ctx.sut.position.value, greaterThan(const Duration(seconds: 100)));
    });

    /// Its second jump never ends.
    void hangNextTime(FakeSession session) => session.onSeek = () {
      if (session.landings.isNotEmpty) {
        session.holdSeek = Completer();
      }
    };

    test('gets there when going further back takes the player too long', () async {
      final ctx = await play();
      await ctx.advance(const Duration(seconds: 42));
      hangNextTime(ctx.player.current);
      ctx.player.onOpen = hangNextTime;

      await ctx.sut.seekTo(const Duration(seconds: 32));
      await settle(ctx);
      await ctx.advance(seekLimit, isMoving: false);
      await settle(ctx);

      expect(ctx.player.sessions, hasLength(2));
      expect(ctx.player.current.landings.map((landing) => landing.inSeconds), [30]);
      expect(ctx.sut.position.value, greaterThan(const Duration(seconds: 30)));
    });

    test('is made anew from where it is opened when someone wants to be elsewhere by then', () async {
      final ctx = await play();
      await ctx.advance(const Duration(seconds: 602));
      hangNextTime(ctx.player.current);
      await ctx.sut.seekTo(const Duration(seconds: 592));
      await settle(ctx);
      final hold = ctx.player.holdPrepare = Completer();
      unawaited(ctx.advance(seekLimit, isMoving: false));
      await ctx.settle();
      expect(ctx.player.sessions, hasLength(2));

      await ctx.sut.seekTo(_minute * 5);
      hold.complete();
      await ctx.settle();

      expect(ctx.player.current.log, contains('seek 300'));
      expect(ctx.sut.position.value, _minute * 5);
    });

    test('is let be when it goes ahead', () async {
      final ctx = await play();
      await ctx.advance(const Duration(seconds: 42));

      await ctx.sut.seekTo(const Duration(seconds: 52));
      await settle(ctx);

      expect(ctx.player.current.landings.map((landing) => landing.inSeconds), [60]);
    });
  });

  test('a jump that takes the server long is not taken for a picture that stands still', () async {
    final ctx = TestContext(isDirect: false);
    await ctx.sut.start(ctx.item);
    await ctx.advance(_minute);
    ctx.player.current.onSeek = () => ctx.now = ctx.now.add(const Duration(seconds: 20));

    await ctx.sut.seekTo(_minute * 10);
    await ctx.advance(_moment, isMoving: false);

    expect(ctx.notices, isEmpty);
    expect(ctx.player.sessions, hasLength(1));
  });

  test('a jump in a video that the server makes may end elsewhere', () async {
    final ctx = TestContext(isDirect: false);
    await ctx.sut.start(ctx.item);
    await ctx.advance(_minute);
    ctx.player.current.isIgnoringSeeks = true;
    await ctx.sut.seekTo(_minute * 10);

    await ctx.advance(_moment);
    await ctx.advance(_moment);

    expect(ctx.player.sessions, hasLength(1));
    expect(ctx.sut.position.value, _minute + _moment * 2);
  });

  group('a player that goes back to the start by itself', () {
    test('is opened again at the last good place, which is all the server hears of', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      await ctx.advance(_minute);
      ctx.player.current.position = Duration.zero;

      await ctx.advance(progressReportInterval, isMoving: false);
      expect(ctx.sut.position.value, _minute);
      await ctx.advance(_moment, isMoving: false);

      expect(ctx.player.sessions, hasLength(2));
      expect(ctx.player.current.isConverted, isFalse);
      expect(ctx.player.current.log, contains('seek 60'));
      final reports = [...ctx.bodies('/Sessions/Playing/Progress'), ...ctx.bodies('/Sessions/Playing/Stopped')];
      expect(reports, isNotEmpty);
      expect(reports.map((report) => report['PositionTicks']), everyElement(_minute.inTicks));
    });

    test('is left alone when it was wrong for a moment', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      await ctx.advance(_minute);

      for (final at in [Duration.zero, _minute + _moment, Duration.zero]) {
        ctx.player.current.position = at;
        await ctx.advance(_moment, isMoving: false);
      }

      expect(ctx.player.sessions, hasLength(1));
      expect(ctx.sut.position.value, _minute + _moment);
    });
  });
}

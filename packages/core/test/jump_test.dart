import 'dart:async';

import 'package:core/core.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'playback_test.dart' show TestContext;

const _minute = Duration(minutes: 1);
const _moment = Duration(milliseconds: 500);

void main() {
  group('a jump in the original file', () {
    /// Has played a minute.
    Future<TestContext> play({bool canConvert = true}) async {
      final ctx = TestContext(canConvert: canConvert);
      await ctx.sut.start(ctx.item);
      await ctx.advance(_minute);
      return ctx;
    }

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

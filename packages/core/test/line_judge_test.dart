import 'package:core/core.dart';
import 'package:test/test.dart';

const _mbit = 1000000;
const _full = 50.0;

/// Takes a look a second.
class TestContext {
  TestContext({this.current = 3, int most = 8}) {
    sut = LineJudge(most: most * _mbit, now: () => now);
  }

  late final LineJudge sut;

  /// In Mbit/s, as everything here.
  double current;
  Iterable<int> steps = qualitySteps;
  var now = DateTime(2026);
  var looks = <LiveSample>[];
  var left = const Duration(hours: 1);
  var speed = 1.0;

  /// In seconds. It goes on for as long as something waits to be shown.
  double position = 0;
  var isSeen = false;

  /// Whether nobody knows for certain how much waits to be shown.
  var isGuess = false;
  ChangeCost cost = (work: firstChangeWork, bits: 0);

  /// What the file itself takes, where only going over to that is seen.
  double? whole;
  var isMade = true;
  var isStandingStill = false;

  /// Whether nothing comes of what is chosen.
  var isGivenUp = false;

  /// The share of each look in which something comes in, where that is known.
  double? busy;

  double? look(double? incoming, double? buffered) {
    now = now.add(const Duration(seconds: 1));
    position += isStandingStill ? 0 : speed;
    looks = [
      ...looks.where((look) => now.difference(look.at) <= liveStatsWindow),
      LiveSample(
        at: now,
        incoming: incoming == null ? null : (incoming * _mbit).round(),
        busy: busy == null || incoming != 0 ? busy : 0,
        position: Duration(milliseconds: (position * 1000).round()),
        buffered: buffered == null || isGuess ? null : Duration(milliseconds: (buffered * 1000).round()),
        least: buffered == null ? null : Duration(milliseconds: (buffered * 1000).round()),
      ),
    ];
    final next = sut.choose(
      looks,
      steps: steps,
      current: (current * _mbit).round(),
      left: left,
      isMade: isMade,
      speed: speed,
      cost: isSeen ? cost : null,
      whole: whole == null ? null : (whole! * _mbit).round(),
    );
    if (next != null) {
      isGivenUp ? sut.noteGivenUp() : sut.noteChange();
    }
    return next == null ? null : next / _mbit;
  }

  /// Looks until something is chosen, for so many seconds at most. [change] is how much more waits to be shown with each.
  ({double? next, int after}) wait(
    int seconds, {
    required List<double> incoming,
    double buffered = _full,
    double change = 0,
  }) {
    for (var second = 0; second < seconds; second++) {
      final next = look(incoming[second % incoming.length], buffered + change * second);
      if (next != null) {
        return (next: next, after: second + 1);
      }
    }
    return (next: null, after: seconds);
  }

  /// Until everything there may be better by, so that only the line decides.
  void rest() => now = now.add(const Duration(minutes: 30));
}

void main() {
  group('a line that has become too slow', () {
    test('gets less before nothing is left to show, and no more than it carries', () {
      final ctx = TestContext(current: 8);

      final (:next, :after) = ctx.wait(60, incoming: [3.6], buffered: 40, change: -0.55);

      expect(next, 3);
      final atThatTime = 40 - 0.55 * after;
      expect(atThatTime, inInclusiveRange(10, 14));
      expect(ctx.sut.speed, (usable: (3.6 * tightSpeed * _mbit).round(), isMost: true, at: ctx.now));
    });

    test('gets a step less even if it just barely fails', () {
      final ctx = TestContext(current: 4);

      expect(ctx.wait(60, incoming: [3.9], buffered: 2, change: -0.1).next, 3);
    });

    test('gets the least there is when it carries even less', () {
      final ctx = TestContext();

      expect(ctx.wait(60, incoming: [0.3], buffered: 20, change: -0.9).next, 0.42);
    });

    // Five seconds in which 0.55 of each are lost, then two pieces of 9 Mbit on half of the line, in which 0.78 are.
    for (final (what, cost, least) in [
      ('as long as it takes to have another ready', (work: const Duration(seconds: 5), bits: 0), 11.5),
      ('longer for a server that is slow', (work: const Duration(seconds: 12), bits: 0), 15.3),
      ('longer for a list that is large', (work: const Duration(seconds: 5), bits: 9000000), 15.4),
      ('never longer than makes sense', (work: const Duration(minutes: 1), bits: 0), 20.0),
    ]) {
      test('gets less with so much left where a player is opened again: $what', () {
        final ctx = TestContext(current: 8)
          ..isSeen = true
          ..cost = cost;

        final (:next, :after) = ctx.wait(90, incoming: [3.6], buffered: 40, change: -0.55);

        expect(next, 3);
        expect(40 - 0.55 * after, closeTo(least, 1));
      });
    }

    test('gets no more than came since the player had enough, where that is seen', () {
      final ctx = TestContext(current: 26, most: 120)
        ..isSeen = true
        ..isMade = false
        ..wait(20, incoming: [26], buffered: 14);

      expect(ctx.wait(8, incoming: [10], buffered: 13.4, change: -0.6).next, 8);
    });

    test('gets less where only a guess says how much there is, and that nothing is left', () {
      final ctx = TestContext()
        ..isSeen = true
        ..isGuess = true;

      expect(ctx.wait(10, incoming: [1.8], buffered: 0).next, 1.5);
      expect(ctx.wait(60, incoming: [3.4], buffered: 0).next, isNull);
    });

    test('is let be at twice the speed while a guess says that nothing is left and enough comes', () {
      final ctx = TestContext()
        ..isSeen = true
        ..isGuess = true
        ..isMade = false
        ..speed = 2;

      expect(ctx.wait(10, incoming: [6.6], buffered: 0).next, isNull);
      expect(ctx.wait(10, incoming: [4.5], buffered: 0).next, 1.5);
    });

    test('keeps up again when as much comes as is watched', () {
      bool keepsUp(double change, {double buffered = 5}) {
        final ctx = TestContext()..wait(6, incoming: [3], buffered: buffered, change: change);
        return LineJudge.keepsUp(ctx.looks, speed: 1);
      }

      expect((keepsUp(0), keepsUp(-0.1), keepsUp(0, buffered: 1)), (true, false, false));
      expect(LineJudge.keepsUp(const [], speed: 1), isFalse);
    });

    test('is let be when there is nothing less', () {
      final ctx = TestContext(current: 0.42);

      expect(ctx.wait(20, incoming: [0.3], buffered: 20, change: -0.9).next, isNull);
    });

    test('is let be while there is enough to show for a long time', () {
      final ctx = TestContext();

      expect(ctx.wait(20, incoming: [2.7], change: -0.1).next, isNull);
    });

    test('is let be when all there is has come', () {
      final ctx = TestContext();

      for (var second = 10; second > 0; second--) {
        ctx.left = Duration(seconds: second + 1);
        expect(ctx.look(0.5, second.toDouble()), isNull);
      }
    });

    test('gets less when the picture stands still already', () {
      final ctx = TestContext()..isStandingStill = true;

      expect(ctx.wait(10, incoming: [1.8], buffered: 0.2, change: 0.6), (next: 1.5, after: 5));
    });

    test('gets less when the picture stops now and then, so that something waits to be shown again', () {
      final ctx = TestContext();
      for (final buffered in [1.0, 0.6, 0.2]) {
        ctx.look(1.8, buffered);
      }
      ctx.isStandingStill = true;

      expect(ctx.look(1.8, 0.8), isNull);
      expect(ctx.look(1.8, 1.4), 1.5);
    });

    test('is too slow for a video that is watched at twice its speed, and not for others', () {
      double? watch(double speed) =>
          (TestContext()..speed = speed).wait(20, incoming: [4], buffered: 10, change: 1.3 - speed).next;

      expect((watch(1), watch(2)), (null, 1.5));
    });

    test('is judged again only by what comes in with the new quality', () {
      final ctx = TestContext(current: 8);
      ctx.current = ctx.wait(20, incoming: [1.8], buffered: 5, change: -0.8).next!;
      expect(ctx.current, 1.5);

      // The last piece of the old one comes to its end.
      final waiting = ctx.looks.last.buffered!.inMilliseconds / 1000;
      expect(ctx.wait(6, incoming: [1.8], buffered: waiting, change: -0.7).next, isNull);
      // Then the new one, and that is too much as well.
      ctx.look(1, waiting + 6);
      expect(ctx.wait(10, incoming: [1], buffered: 2, change: -0.3).next, 0.72);
    });

    test('is judged anew by another player', () {
      final ctx = TestContext(current: 8)..isSeen = true;
      ctx.current = ctx.wait(20, incoming: [1.8], buffered: 9, change: -0.8).next!;
      final waiting = ctx.looks.last.buffered!.inMilliseconds / 1000;
      // The old one goes on until the other quality is ready.
      ctx.wait(3, incoming: [1.8], buffered: waiting, change: -0.8);

      ctx.sut.noteOpening();

      expect(ctx.wait(3, incoming: [1.8], buffered: 1, change: -0.1).next, isNull);
    });

    test('is judged by all that comes in after a jump', () {
      final ctx = TestContext(current: 8);
      ctx.current = ctx.wait(20, incoming: [1.8], buffered: 5, change: -0.8).next!;

      ctx
        ..position = 0
        ..look(null, null);

      expect(ctx.wait(10, incoming: [1], buffered: 2, change: -0.3), (next: 0.72, after: 6));
    });

    test('is let be when the picture stands still, but enough comes in by now', () {
      final ctx = TestContext()..isStandingStill = true;

      expect(ctx.wait(10, incoming: [6], buffered: 0.2, change: 2).next, isNull);
    });
  });

  group('a line that is gone', () {
    test('says nothing, however little is left', () {
      final ctx = TestContext(current: 8);
      ctx.wait(10, incoming: [12]);

      expect(ctx.wait(25, incoming: [0], buffered: 25, change: -1).next, isNull);
    });

    test('says nothing either with the look at which something comes again', () {
      final ctx = TestContext(current: 8);
      ctx.wait(20, incoming: [0], buffered: 24, change: -1);

      expect(ctx.look(0.5, 3.2), isNull);
      expect(ctx.wait(10, incoming: [12], buffered: 3.7, change: 0.5).next, isNull);
    });

    test('is judged anew when it is slow afterwards', () {
      final ctx = TestContext(current: 8);
      ctx.wait(10, incoming: [0], buffered: 20, change: -1);

      expect(ctx.wait(10, incoming: [2], buffered: 9.2, change: -0.75), (next: 1.5, after: 5));
    });
  });

  group('a line with room', () {
    test('gets as much more as it has shown to carry, at once after the start', () {
      final ctx = TestContext();

      final (:next, :after) = ctx.wait(60, incoming: [9], buffered: 2, change: 2);

      expect(next, 6);
      expect(after, inInclusiveRange(8, 18));
      expect(ctx.sut.speed, (usable: (9 * usableSpeed * _mbit).round(), isMost: false, at: ctx.now));
    });

    test('never gets more than anyone wants to pay for', () {
      expect(TestContext(most: 4).wait(60, incoming: [90]).next, 4);
    });

    test('shows what it carries by single pieces once the player is full', () {
      expect(TestContext(current: 1.5).wait(60, incoming: [4.5, 0, 0]).next, 6);
    });

    test('is not taken for faster than that when each piece takes part of two looks, and maybe nearly all of both', () {
      expect(TestContext(current: 1.5).wait(60, incoming: [4, 5, 0]).next, 4);
    });

    test('shows it by how long they took, where that is known', () {
      final ctx = TestContext(current: 1.5)..busy = 0.4;

      expect(ctx.wait(60, incoming: [4.5, 0, 0]).next, 6);
      expect(ctx.sut.speed?.usable, closeTo(4.5 / 0.4 * usableSpeed * _mbit, 1));
    });

    test('shows nothing by a moment', () {
      final ctx = TestContext(current: 1.5)..busy = 0.01;

      expect(ctx.wait(20, incoming: [1.4, 0, 0]).next, isNull);
    });

    test('shows nothing of what it carries as long as nothing comes in', () {
      final ctx = TestContext(current: 1.5);

      expect(ctx.wait(60, incoming: [0]).next, isNull);
      expect(ctx.sut.speed?.usable, 1.5 * _mbit);
    });

    test('gets no more as long as little waits to be shown', () {
      final ctx = TestContext()..rest();

      expect(ctx.wait(60, incoming: [9], buffered: 14).next, isNull);
      expect(ctx.sut.speed, isNull);
    });

    test('gets no more when that would not fit', () {
      final ctx = TestContext()..rest();

      expect(ctx.wait(60, incoming: [3]).next, isNull);
      expect(ctx.sut.speed?.usable, 3 * _mbit);
    });

    test('gets one step more to see whether that fits, after a minute', () {
      final ctx = TestContext();

      expect(ctx.wait(100, incoming: [4.5]), (next: 4, after: tryRest.inSeconds));
    });

    test('rests between two steps', () {
      final ctx = TestContext();
      ctx.current = ctx.wait(60, incoming: [6]).next!;

      expect((ctx.current, ctx.wait(60, incoming: [12])), (4, (next: 8, after: climbRest.inSeconds)));
    });

    test('rests for longer where the picture is gone for a moment', () {
      final ctx = TestContext()..isSeen = true;

      expect(ctx.wait(400, incoming: [20]), (next: 8, after: seenClimbRest.inSeconds));
    });

    test('is tried again a minute after nothing came of it, and not after five', () {
      final ctx = TestContext()
        ..isSeen = true
        ..isGivenUp = true;
      expect(ctx.wait(400, incoming: [20]), (next: 8, after: seenClimbRest.inSeconds));

      expect(ctx.wait(400, incoming: [20]), (next: 8, after: tryRest.inSeconds));
    });

    test('has to have more of it there, and nothing is only tried', () {
      double? wait({required bool isSeen}) =>
          (TestContext(current: 4)..isSeen = isSeen).wait(400, incoming: [6.8]).next;

      expect((wait(isSeen: false), wait(isSeen: true)), (6, null));
      expect((TestContext(current: 4)..isSeen = true).wait(400, incoming: [10.1]).next, 6);
    });
  });

  group('a file that the player has to be opened again for', () {
    TestContext newContext({double file = 4.5, double current = 3}) => TestContext(current: current)
      ..steps = [
        for (final step in automaticQualitySteps)
          if (step < file * _mbit) step,
      ]
      ..whole = file;

    test('comes after five minutes with room', () {
      final ctx = newContext();

      expect(ctx.wait(600, incoming: [20]), (next: 4.5, after: seenClimbRest.inSeconds));
    });

    test('comes only after the best of those that nobody sees', () {
      final ctx = newContext(file: 8)..rest();
      expect(ctx.wait(60, incoming: [20]).next, 6);

      ctx.current = 6;

      expect(ctx.wait(600, incoming: [20]), (next: 8, after: seenClimbRest.inSeconds));
    });

    for (final (why, file, current, line) in [
      ('hardly better than what the server makes of it', 7.5, 6.0, 20.0),
      ('more than anyone wants to pay for', 9.0, 6.0, 20.0),
      ('too much for a line without plenty of room', 4.5, 3.0, 6.0),
    ]) {
      test('does not come when it is $why', () {
        final ctx = newContext(file: file, current: current)
          ..steps = const []
          ..rest();

        expect(ctx.wait(120, incoming: [line]).next, isNull);
      });
    }

    test('rests when it was too much', () {
      final ctx = newContext()
        ..rest()
        ..sut.noteFall(from: 9 * _mbit ~/ 2)
        ..sut.noteFall(from: 9 * _mbit ~/ 2);

      expect(ctx.wait(1200, incoming: [10]), (next: 4.5, after: tooMuchRest.inSeconds * 2));
    });
  });

  group('a quality that was too much', () {
    TestContext fall() {
      final ctx = TestContext(current: 6);
      ctx.current = ctx.wait(60, incoming: [4], buffered: 10, change: -0.3).next!;
      expect(ctx.current, 3);
      return ctx;
    }

    test('does not come back at once, but one below it does after a minute', () {
      final ctx = fall();

      expect(ctx.wait(100, incoming: [20]), (next: 4, after: fallRest.inSeconds));
      ctx.current = 4;
      expect(ctx.wait(200, incoming: [20]).next, isNull);
    });

    test('is tried again after five minutes, and after ten when it was too much again', () {
      final ctx = fall()..current = 4;
      expect(ctx.wait(600, incoming: [20]), (next: 8, after: tooMuchRest.inSeconds));

      ctx.current = 8;
      // A jump.
      ctx.look(null, null);
      ctx.wait(60, incoming: [5], buffered: 10, change: -0.3);
      ctx.current = 6;

      expect(ctx.wait(1000, incoming: [20]), (next: 8, after: tooMuchRest.inSeconds * 2));
    });

    test('rests no longer than one below it on a line that has become much faster, but only the first time', () {
      final ctx = fall();

      expect(ctx.wait(200, incoming: [30]), (next: 8, after: fallRest.inSeconds));

      ctx.current = 8;
      // A jump.
      ctx.look(null, null);
      ctx.current = ctx.wait(60, incoming: [5], buffered: 10, change: -0.3).next!;
      ctx.current = ctx.wait(200, incoming: [40]).next!;

      expect(ctx.current, 6);
      expect(ctx.wait(200, incoming: [40]).next, isNull);
    });

    test('was not too much where the player began anew before the change', () {
      final ctx = TestContext(current: 6)
        ..isGivenUp = true
        ..wait(60, incoming: [4], buffered: 10, change: -0.3)
        ..sut.noteOpening()
        ..sut.noteChange();

      expect(ctx.wait(200, incoming: [20]).next, 8);
    });

    test('was not too much where nothing came of getting less, because the line had more again', () {
      final ctx = TestContext(current: 6)..isGivenUp = true;
      expect(ctx.wait(60, incoming: [4], buffered: 10, change: -0.3).next, 3);

      expect(ctx.wait(100, incoming: [20]), (next: 8, after: tryRest.inSeconds));
    });

    test('rests as well when somebody else saw that it was too much', () {
      final ctx = TestContext()..sut.noteFall(from: 4 * _mbit);

      expect(ctx.wait(200, incoming: [15]).next, isNull);
    });
  });

  for (final (what, incoming, buffered) in [('comes in', null, 5.0), ('waits to be shown', 2.0, null)]) {
    test('says nothing where nobody knows how much $what', () {
      final ctx = TestContext();

      expect([for (var second = 0; second < 90; second++) ctx.look(incoming, buffered)], everyElement(isNull));
    });
  }
}

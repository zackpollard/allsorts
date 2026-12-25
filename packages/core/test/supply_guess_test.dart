import 'package:core/core.dart';
import 'package:test/test.dart';

const _mbit = 1000000;

/// A player that loads up to 19 seconds ahead of a video of 3 Mbit/s, looked at once a second.
class TestContext {
  final sut = SupplyGuess();
  double position = 100;
  double _received = 0;

  /// What it says after a look before which so many Mbit came.
  double look(double incoming, {double? known, bool isStalled = false, bool isResting = false}) {
    _received += incoming * _mbit / 8 * lineOverhead;
    position += isStalled ? 0 : 1;
    final guess = sut.measure(
      known: known == null ? null : Duration(milliseconds: (known * 1000).round()),
      received: _received.round(),
      position: Duration(milliseconds: (position * 1000).round()),
      isStalled: isStalled,
      isResting: isResting,
      bitrate: 3 * _mbit,
      ahead: const Duration(seconds: 19),
    );
    return guess.inMilliseconds / 1000;
  }
}

void main() {
  late TestContext ctx;
  setUp(() => ctx = TestContext());

  test('counts on from what was known', () {
    ctx.look(3, known: 10);

    expect(ctx.look(3), closeTo(10, 0.01));
    expect(ctx.look(1.5), closeTo(9.5, 0.01));
    expect(ctx.look(0, known: 4), 4);
  });

  test('begins with nothing', () {
    expect(ctx.look(3), 0);
    expect(ctx.look(6), closeTo(1, 0.01));
  });

  test('takes a player that begins to rest for a full one, and counts on through the rest', () {
    ctx.look(3);

    expect([ctx.look(0, isResting: true), ctx.look(0, isResting: true), ctx.look(3)], [19, 18, 18]);
    expect(ctx.look(0, isResting: true), 19);
  });

  test('never says that there is more than the player holds, nor less than nothing', () {
    ctx.look(3, known: 18);

    expect(ctx.look(30), 19);
    for (var second = 0; second < 30; second++) {
      ctx.look(0);
    }
    expect(ctx.look(0), 0);
  });

  test('is old when the player did not rest for a while, until it does', () {
    ctx.look(3, known: 10);
    for (var second = 0; second < guessLifetime.inSeconds; second++) {
      ctx.look(3);
    }
    expect(ctx.sut.isOld, isFalse);

    ctx.look(3);
    expect(ctx.sut.isOld, isTrue);

    ctx.look(0, isResting: true);
    expect(ctx.sut.isOld, isFalse);
  });

  test('knows that nothing is left once the picture stops, and what has come since then', () {
    ctx.look(3, known: 5);

    expect(ctx.look(0, isStalled: true, isResting: true), 0);
    expect(ctx.look(6, isStalled: true), closeTo(2, 0.01));
  });
}

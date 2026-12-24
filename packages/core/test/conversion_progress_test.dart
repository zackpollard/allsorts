import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

const _length = Duration(minutes: 100);

/// Someone who asks the server every three seconds, as the information about what plays does.
class _Context {
  var now = DateTime.utc(2026);
  Object place = 1;
  late final sut = ConversionProgress(now: () => now);

  void hear(double? percent) => sut.hear(
    TranscodingInfo.of(completionPercentage: percent),
    place: place,
    length: _length,
  );

  void hearNothing() => sut.hear(null, place: place, length: _length);

  void wait([int seconds = 3]) => now = now.add(Duration(seconds: seconds));
}

void main() {
  test('goes on as fast as the video from where the server said it is', () {
    final ctx = _Context()..hear(20);
    expect((ctx.sut.percent, ctx.sut.made), (20, const Duration(minutes: 20)));

    ctx.wait(2);

    expect((ctx.sut.percent, ctx.sut.made), (20, const Duration(minutes: 20, seconds: 2)));
  });

  test('knows that all of it is ready once the server falls silent, without forgetting in between', () {
    final ctx = _Context()..hear(98);
    for (var i = 0; i < 2; i++) {
      ctx
        ..wait()
        ..hear(null);
      expect(ctx.sut.made, isNotNull);
    }
    expect(ctx.sut.percent, 100);

    for (var i = 0; i < 100; i++) {
      ctx
        ..wait()
        ..hear(null);
    }

    expect((ctx.sut.percent, ctx.sut.made), (100, _length));
  });

  test('takes a server that says nothing from the beginning for one that is done, but not at once', () {
    final ctx = _Context()..hear(null);
    ctx
      ..wait()
      ..hear(null);
    expect((ctx.sut.percent, ctx.sut.made), (null, null));

    ctx
      ..wait()
      ..hear(null);

    expect((ctx.sut.percent, ctx.sut.made), (100, _length));
  });

  test('knows at once, for someone who looks again later', () {
    final ctx = _Context()
      ..hear(98)
      ..wait(600);
    expect((ctx.sut.percent, ctx.sut.made), (null, null));

    ctx.hear(null);

    expect(ctx.sut.percent, 100);
  });

  test('goes by the last word when the server speaks again after a silence', () {
    final ctx = _Context()
      ..hear(null)
      ..wait(6)
      ..hear(null)
      ..wait()
      ..hear(40);

    expect((ctx.sut.percent, ctx.sut.made), (40, const Duration(minutes: 40)));
  });

  test('learns nothing from an answer without it', () {
    final ctx = _Context()..hear(20);

    ctx
      ..wait(6)
      ..hearNothing();
    expect(ctx.sut.percent, 20);
    ctx
      ..wait()
      ..hearNothing();

    expect((ctx.sut.percent, ctx.sut.made), (null, null));
  });

  test('begins anew after a jump and with another video', () {
    final ctx = _Context()
      ..hear(98)
      ..wait(6)
      ..hear(null);

    ctx
      ..place = 2
      ..hear(null);

    expect((ctx.sut.percent, ctx.sut.made), (null, null));
  });

  test('remembers for longer than it takes to know', () => expect(conversionMemory, greaterThan(conversionSilence)));
}

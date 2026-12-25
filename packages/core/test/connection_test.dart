import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

const NetworkWay _mobile = (kind: NetworkKind.costly, id: 'mobile');
const NetworkWay _cafe = (kind: NetworkKind.free, id: 'cafe');

class TestContext {
  TestContext({required bool isAtHome}) {
    server.answers['GET /System/Endpoint'] = {'IsInNetwork': isAtHome};
  }

  final server = FakeServer();
  final device = DevicePreferences(MemoryStore());
  final network = FakeNetwork();
  var now = DateTime(2026);
  late final sut = Connection(
    client: server.client(),
    device: device,
    logger: MemoryLogger(),
    network: network,
    now: () => now,
  );

  Iterable<ApiRequest> get questions => server.to('/System/Endpoint');

  Iterable<ApiRequest> get speedTests => server.to('/Playback/BitrateTest');

  /// Has every download take this long.
  void setPace(Duration pace) => server.answers['GET /Playback/BitrateTest'] = () {
    now = now.add(pace);
    return null;
  };
}

Quality _limit(int? most) => most == null ? Quality.best : Quality.upTo(most);

void main() {
  test('offers only qualities that change something', () {
    expect(listQualities(), qualitySteps);
    expect(listQualities(fileBitrate: 3000000), [1500000, 720000, 420000]);
    expect(listQualities(fileBitrate: 100000), isEmpty);
    expect(listQualities(fileBitrate: 100000, chosen: qualitySteps.first), [qualitySteps.first]);
  });

  test('measures nothing at home', () async {
    final ctx = TestContext(isAtHome: true);
    ctx.device.qualityAway.value = const Quality.upTo(4000000);

    expect(await ctx.sut.getLimit(), (chosen: null, measured: null));
    expect(ctx.speedTests, isEmpty);
  });

  test('uses the choice made for elsewhere', () async {
    final ctx = TestContext(isAtHome: false);
    ctx.device
      ..quality.value = const Quality.upTo(80000000)
      ..qualityAway.value = const Quality.upTo(4000000);

    expect(await ctx.sut.getLimit(), (chosen: 4000000, measured: null));
    expect(ctx.speedTests, isEmpty);
  });

  test('measures elsewhere, with larger downloads as long as the line is fast', () async {
    final ctx = TestContext(isAtHome: false)..setPace(const Duration(milliseconds: 100));

    final limit = await ctx.sut.getLimit();

    expect(limit.measured, 240000000 * usableSpeed);
    expect(ctx.speedTests.map((request) => request.uri.query), ['size=500000', 'size=1000000', 'size=3000000']);
  });

  test('stops at the first download that shows a slow line, and asks again only after an hour', () async {
    final ctx = TestContext(isAtHome: false)..setPace(const Duration(seconds: 2));

    expect((await ctx.sut.getLimit()).measured, 4000000 * usableSpeed);
    expect(ctx.speedTests, hasLength(2));
    await ctx.sut.getLimit();
    expect(ctx.speedTests, hasLength(2));
    ctx.now = ctx.now.add(speedTestLifetime);
    await ctx.sut.getLimit();

    expect(ctx.speedTests, hasLength(4));
  });

  test('knows the limit without a test at home, by choice, and for an hour after one', () async {
    expect(await TestContext(isAtHome: true).sut.getKnownLimit(), (chosen: null, measured: null));
    final ctx = TestContext(isAtHome: false)..setPace(const Duration(seconds: 1));

    expect(await ctx.sut.getKnownLimit(), isNull);
    expect(ctx.speedTests, isEmpty);
    final limit = await ctx.sut.getLimit();
    expect(await ctx.sut.getKnownLimit(), limit);
    ctx.now = ctx.now.add(speedTestLifetime);
    expect(await ctx.sut.getKnownLimit(), isNull);
    ctx.device.qualityAway.value = const Quality.upTo(4000000);
    expect(await ctx.sut.getKnownLimit(), (chosen: 4000000, measured: null));
  });

  test('counts a download that never ends as a slow line', () async {
    final ctx = TestContext(isAtHome: false);
    ctx.server.answers['GET /Playback/BitrateTest'] = Completer<Object?>();
    final timers = HeldTimers();
    final limit = timers.run(ctx.sut.getLimit);
    await pumpEventQueue();

    ctx.now = ctx.now.add(speedTestLimit);
    timers.fire();
    await pumpEventQueue();
    ctx.now = ctx.now.add(speedTestLimit);
    timers.fire();

    expect((await limit).measured, 1600000 * usableSpeed);
  });

  test('takes a server that does not say for one at home, and asks again next time', () async {
    final ctx = TestContext(isAtHome: false);
    ctx.server.answers['GET /System/Endpoint'] = const ServerUnreachable('');
    expect(await ctx.sut.isAtHome(), isTrue);

    ctx.server.answers['GET /System/Endpoint'] = {'IsInNetwork': false};

    expect(await ctx.sut.isAtHome(), isFalse);
  });

  group('where every byte costs something', () {
    test('a video begins with a careful quality, and nothing is asked or tried out', () async {
      final ctx = TestContext(isAtHome: false)..network.way.value = _mobile;
      ctx.device
        ..quality.value = const Quality.upTo(80000000)
        ..qualityAway.value = const Quality.upTo(20000000);

      expect(await ctx.sut.getLimit(), (chosen: costlyBitrate, measured: null));
      expect(await ctx.sut.getKnownLimit(), (chosen: costlyBitrate, measured: null));
      expect(ctx.server.requests, isEmpty);
    });

    for (final chosen in [420000, null]) {
      test('the choice of ${chosen ?? 'no limit'} counts, and changes no other', () async {
        final ctx = TestContext(isAtHome: false)..network.way.value = _mobile;

        (await ctx.sut.getQuality()).value = _limit(chosen);

        expect(await ctx.sut.getLimit(), (chosen: chosen, measured: null));
        expect((ctx.device.quality.value, ctx.device.qualityAway.value), (Quality.best, Quality.automatic));
        expect(ctx.server.requests, isEmpty);
      });
    }

    for (final (everywhere, costly, limit, limitAtHome) in [
      (null, null, null, null),
      (320000, null, 320000, 320000),
      (null, 128000, 128000, null),
      (320000, 128000, 128000, 320000),
      (128000, 320000, 128000, 128000),
    ]) {
      test('music has ${limit ?? 'no limit'} with $everywhere everywhere and $costly there', () async {
        final ctx = TestContext(isAtHome: true)
          ..device.musicQuality.value = _limit(everywhere)
          ..device.musicQualityCostly.value = _limit(costly);

        expect((ctx.sut.musicLimit, ctx.sut.musicQuality), (limitAtHome, ctx.device.musicQuality));
        ctx.network.way.value = _mobile;

        expect(ctx.sut.musicLimit, limit);
        expect(await ctx.sut.getLimit(isMusic: true), (chosen: limit, measured: null));
        expect(ctx.sut.musicQuality, ctx.device.musicQualityCostly);
      });
    }
  });

  group('on another way out to the same address', () {
    test('asks again whether it is at home, and once only on each', () async {
      final ctx = TestContext(isAtHome: true);
      expect(await ctx.sut.isAtHome(), isTrue);

      ctx.server.answers['GET /System/Endpoint'] = {'IsInNetwork': false};
      expect(await ctx.sut.isAtHome(), isTrue);
      ctx.network.way.value = _cafe;

      expect(await ctx.sut.isAtHome(), isFalse);
      expect(await ctx.sut.isAtHome(), isFalse);
      expect(ctx.questions, hasLength(2));
    });

    test('believes no answer that was given on the way before', () async {
      final ctx = TestContext(isAtHome: true);
      final answers = [Completer<Object?>(), Completer<Object?>()];
      ctx.server.answers['GET /System/Endpoint'] = Sequence(answers);
      final isAtHome = ctx.sut.isAtHome();
      await pumpEventQueue();

      ctx.network.way.value = _cafe;
      answers.first.complete({'IsInNetwork': true});
      await pumpEventQueue();
      answers.last.complete({'IsInNetwork': false});

      expect(await isAtHome, isFalse);
    });

    test('someone who leaves the house during the question gets the careful quality', () async {
      final ctx = TestContext(isAtHome: true);
      final answer = Completer<Object?>();
      ctx.server.answers['GET /System/Endpoint'] = answer;
      final limit = ctx.sut.getLimit();
      await pumpEventQueue();

      ctx.network.way.value = _mobile;
      answer.complete({'IsInNetwork': true});

      expect(await limit, (chosen: costlyBitrate, measured: null));
    });

    test('measures anew, and keeps nothing of a test that began on the way before', () async {
      final ctx = TestContext(isAtHome: false);
      final download = Completer<Object?>();
      ctx.server.answers['GET /Playback/BitrateTest'] = download;
      final limit = ctx.sut.getLimit();
      await pumpEventQueue();

      ctx.network.way.value = _cafe;
      ctx.now = ctx.now.add(const Duration(seconds: 1));
      download.complete(null);
      await limit;

      expect(await ctx.sut.getKnownLimit(), isNull);
    });

    test('says so, but not when there is none at all, and not to those who left', () async {
      final ctx = TestContext(isAtHome: true);
      var moves = 0;
      final stop = ctx.sut.listen(() => moves++);

      ctx.network.way.value = _mobile;
      expect(moves, 1);
      ctx.network.way.value = (kind: NetworkKind.none, id: '');
      expect(moves, 1);
      ctx.network.way.value = _cafe;
      expect(moves, 2);
      stop();
      ctx.network.way.value = _mobile;

      expect(moves, 2);
    });
  });

  test('knows no limit while the server cannot be reached', () async {
    final ctx = TestContext(isAtHome: false);
    ctx.server.answers['GET /System/Endpoint'] = const ServerUnreachable('');

    expect(await ctx.sut.getKnownLimit(), isNull);
  });
}

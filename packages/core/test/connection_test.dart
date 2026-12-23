import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

class TestContext {
  TestContext({required bool isAtHome}) {
    server.answers['GET /System/Endpoint'] = {'IsInNetwork': isAtHome};
  }

  final server = FakeServer();
  final device = DevicePreferences(MemoryStore());
  var now = DateTime(2026);
  late final sut = Connection(client: server.client(), device: device, logger: MemoryLogger(), now: () => now);

  Iterable<ApiRequest> get speedTests => server.to('/Playback/BitrateTest');

  /// Has every download take this long.
  void setPace(Duration pace) => server.answers['GET /Playback/BitrateTest'] = () {
    now = now.add(pace);
    return null;
  };
}

void main() {
  test('offers only qualities that change something', () {
    expect(listQualities(), qualitySteps);
    expect(listQualities(fileBitrate: 3000000), [1500000, 720000, 420000]);
    expect(listQualities(fileBitrate: 100000), isEmpty);
    expect(listQualities(fileBitrate: 100000, chosen: qualitySteps.first), [qualitySteps.first]);
  });

  test('measures nothing at home', () async {
    final ctx = TestContext(isAtHome: true);
    ctx.device.maxBitrateAway.value = 4000000;

    expect(await ctx.sut.getLimit(), (chosen: null, measured: null));
    expect(ctx.speedTests, isEmpty);
  });

  test('uses the choice made for elsewhere', () async {
    final ctx = TestContext(isAtHome: false);
    ctx.device
      ..maxBitrate.value = 80000000
      ..maxBitrateAway.value = 4000000;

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
    ctx.device.maxBitrateAway.value = 4000000;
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
}

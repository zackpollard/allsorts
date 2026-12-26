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

const BitrateLimit _none = (chosen: null, measured: null, automatic: null, custom: null);

BitrateLimit _upTo(int? chosen) => (chosen: chosen, measured: null, automatic: null, custom: null);

BitrateLimit _following(int measured, {required int most}) =>
    (chosen: null, measured: measured, automatic: most, custom: null);

/// What playing has shown of the line.
LineSpeed _speed(int usable, {bool isMost = false}) => (usable: usable, isMost: isMost, at: DateTime(2026));

Quality _limit(int? most) => most == null ? Quality.best : Quality.upTo(most);

void main() {
  test('offers only qualities that change something', () {
    expect(listQualities(), qualitySteps);
    expect(listQualities(fileBitrate: 3000000), [1500000, 720000, 420000]);
    expect(listQualities(fileBitrate: 100000), isEmpty);
    expect(listQualities(fileBitrate: 100000, steps: musicQualitySteps), [96000, 64000]);
    expect(listQualities(fileBitrate: 100000, chosen: qualitySteps.first), [qualitySteps.first]);
  });

  test('measures nothing at home', () async {
    final ctx = TestContext(isAtHome: true);
    ctx.device.qualityAway.value = const Quality.upTo(4000000);

    expect(await ctx.sut.getLimit(), _none);
    expect(ctx.speedTests, isEmpty);
  });

  test('uses the choice made for elsewhere', () async {
    final ctx = TestContext(isAtHome: false);
    ctx.device
      ..quality.value = const Quality.upTo(80000000)
      ..qualityAway.value = const Quality.upTo(4000000);

    expect(await ctx.sut.getLimit(), _upTo(4000000));
    expect(ctx.speedTests, isEmpty);
  });

  group('a quality with a codec', () {
    const custom = CustomQuality(codec: 'hevc', lines: 720, most: 3000000);
    const BitrateLimit limit = (chosen: 3000000, measured: null, automatic: null, custom: custom);

    test('comes with its bitrate, and does not follow the line', () async {
      final ctx = TestContext(isAtHome: false);
      ctx.device.qualityAway.value = const Quality.custom(custom);

      expect(await ctx.sut.getLimit(), limit);
      expect(await ctx.sut.getKnownLimit(), limit);
      expect(ctx.speedTests, isEmpty);
    });

    test('has no limit where nobody chose a bitrate', () async {
      final ctx = TestContext(isAtHome: true);
      ctx.device.quality.value = const Quality.custom(CustomQuality(codec: 'hevc'));

      expect((await ctx.sut.getLimit()).chosen, isNull);
    });

    for (final (name, isAtHome, isCostly) in [
      ('at home', true, false),
      ('elsewhere', false, false),
      ('on mobile data', false, true),
    ]) {
      test('goes before what was chosen for $name when somebody wants it for once', () async {
        final ctx = TestContext(isAtHome: isAtHome);
        ctx.network.way.value = isCostly ? _mobile : ctx.network.way.value;

        expect(await ctx.sut.getLimit(instead: const Quality.custom(custom)), limit);
        expect(ctx.device.quality.value, Quality.best);
      });
    }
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
    expect(await TestContext(isAtHome: true).sut.getKnownLimit(), _none);
    final ctx = TestContext(isAtHome: false)..setPace(const Duration(seconds: 1));

    expect(await ctx.sut.getKnownLimit(), isNull);
    expect(ctx.speedTests, isEmpty);
    final limit = await ctx.sut.getLimit();
    expect(await ctx.sut.getKnownLimit(), limit);
    ctx.now = ctx.now.add(speedTestLifetime);
    expect(await ctx.sut.getKnownLimit(), isNull);
    ctx.device.qualityAway.value = const Quality.upTo(4000000);
    expect(await ctx.sut.getKnownLimit(), _upTo(4000000));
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

      expect(await ctx.sut.getLimit(), _following(costlyBitrate, most: mostCostlyBitrate));
      expect(await ctx.sut.getKnownLimit(), _following(costlyBitrate, most: mostCostlyBitrate));
      expect(ctx.server.requests, isEmpty);
    });

    for (final chosen in [420000, null]) {
      test('the choice of ${chosen ?? 'no limit'} counts, and changes no other', () async {
        final ctx = TestContext(isAtHome: false)..network.way.value = _mobile;

        (await ctx.sut.getQuality()).value = _limit(chosen);

        expect(await ctx.sut.getLimit(), _upTo(chosen));
        expect((ctx.device.quality.value, ctx.device.qualityAway.value), (Quality.best, Quality.automatic));
        expect(ctx.server.requests, isEmpty);
      });
    }

    for (final (everywhere, costly, limit, limitAtHome) in [
      (Quality.best, Quality.best, _none, _none),
      (_limit(320000), Quality.best, _upTo(320000), _upTo(320000)),
      (Quality.best, _limit(128000), _upTo(128000), _none),
      (_limit(320000), _limit(128000), _upTo(128000), _upTo(320000)),
      (_limit(128000), _limit(320000), _upTo(128000), _upTo(128000)),
      (Quality.automatic, _limit(128000), _upTo(128000), _following(qualitySteps.first, most: qualitySteps.first)),
      (_limit(320000), Quality.automatic, _following(320000, most: 320000), _upTo(320000)),
      (Quality.best, Quality.automatic, _following(mostCostlyMusicBitrate, most: mostCostlyMusicBitrate), _none),
    ]) {
      test('music has $limit with $everywhere everywhere and $costly there', () async {
        final ctx = TestContext(isAtHome: true)
          ..device.musicQuality.value = everywhere
          ..device.musicQualityCostly.value = costly;

        expect(await ctx.sut.getLimit(isMusic: true), limitAtHome);
        expect(ctx.sut.musicQuality, ctx.device.musicQuality);
        ctx.network.way.value = _mobile;

        expect(await ctx.sut.getLimit(isMusic: true), limit);
        expect(ctx.sut.musicQuality, ctx.device.musicQualityCostly);
        expect(ctx.speedTests, isEmpty);
      });
    }

    test('nobody has to choose anything for music to follow the line there', () {
      expect(DevicePreferences(MemoryStore()).musicQualityCostly.value, Quality.automatic);
    });
  });

  group('a line that has been playing', () {
    test('is known for an hour where it costs something', () async {
      final ctx = TestContext(isAtHome: false)..network.way.value = _mobile;

      ctx.sut.learnSpeed(_speed(5000000));

      expect((await ctx.sut.getLimit()).measured, 5000000);
      ctx.now = ctx.now.add(speedTestLifetime);
      expect((await ctx.sut.getLimit()).measured, costlyBitrate);
      expect(ctx.speedTests, isEmpty);
    });

    test(
      'counts for an hour elsewhere when it is more than the test has shown, and for no longer when it is not',
      () async {
        final ctx = TestContext(isAtHome: false)..setPace(const Duration(seconds: 1));
        final tested = (await ctx.sut.getLimit()).measured!;
        final tests = ctx.speedTests.length;

        ctx.sut.learnSpeed(_speed(tested + 1));
        ctx.now = ctx.now.add(speedTestLifetime ~/ 2);
        ctx.sut.learnSpeed(_speed(tested));

        expect((await ctx.sut.getLimit()).measured, tested + 1);
        expect(ctx.speedTests, hasLength(tests));
        ctx.now = ctx.now.add(speedTestLifetime ~/ 2);
        ctx.sut.learnSpeed(_speed(tested));
        expect((await ctx.sut.getLimit()).measured, tested);
        expect(ctx.speedTests.length, greaterThan(tests));
      },
    );

    test('that was too slow is soon tried out again where that costs nothing', () async {
      final ctx = TestContext(isAtHome: false);

      ctx.sut.learnSpeed(_speed(2000000, isMost: true));

      expect(await ctx.sut.getLimit(), _following(2000000, most: qualitySteps.first));
      expect(ctx.speedTests, isEmpty);
      ctx.now = ctx.now.add(tooMuchRest);
      await ctx.sut.getLimit();
      expect(ctx.speedTests, isNotEmpty);
    });

    test('is not taken for slower than it was seen, until it was too slow', () async {
      final ctx = TestContext(isAtHome: false)..network.way.value = _mobile;

      ctx.sut
        ..learnSpeed(_speed(6000000))
        ..learnSpeed(_speed(2000000));
      expect((await ctx.sut.getLimit()).measured, 6000000);
      ctx.sut.learnSpeed(_speed(2000000, isMost: true));

      expect((await ctx.sut.getLimit()).measured, 2000000);
      expect((await ctx.sut.getLimit(isMusic: true)).measured, mostCostlyMusicBitrate);
    });

    test('may carry more than what needs less than a careful beginning has shown', () async {
      final ctx = TestContext(isAtHome: false)..network.way.value = _mobile;

      ctx.sut.learnSpeed(_speed(costlyBitrate - 1));
      expect((await ctx.sut.getLimit()).measured, costlyBitrate);

      ctx.sut
        ..learnSpeed(_speed(1000000, isMost: true))
        ..learnSpeed(_speed(2000000));
      expect((await ctx.sut.getLimit()).measured, 2000000);
    });

    test('may carry more than anyone wants to pay for', () async {
      final ctx = TestContext(isAtHome: false)..network.way.value = _mobile;

      ctx.sut.learnSpeed(_speed(50000000));

      expect(await ctx.sut.getLimit(), _following(mostCostlyBitrate, most: mostCostlyBitrate));
    });

    test('says nothing about the next one', () async {
      final ctx = TestContext(isAtHome: false)..network.way.value = _cafe;
      ctx.sut.learnSpeed(_speed(6000000, isMost: true));

      ctx.network.way.value = _mobile;

      expect((await ctx.sut.getLimit()).measured, costlyBitrate);
    });
  });

  test('begins with the best at home for someone who wants it to follow the line there, too', () async {
    final ctx = TestContext(isAtHome: true)..device.quality.value = Quality.automatic;

    expect(await ctx.sut.getLimit(), _following(qualitySteps.first, most: qualitySteps.first));
    expect(ctx.speedTests, isEmpty);
  });

  test('tries nothing out elsewhere for someone who wants the best there', () async {
    final ctx = TestContext(isAtHome: false)..device.qualityAway.value = Quality.best;

    expect(await ctx.sut.getLimit(), _none);
    expect(ctx.speedTests, isEmpty);
  });

  test('knows the limit of music without a test where one was chosen', () async {
    final ctx = TestContext(isAtHome: false);
    expect(await ctx.sut.getKnownLimit(isMusic: true), isNull);

    ctx.device.musicQuality.value = const Quality.upTo(320000);

    expect(await ctx.sut.getKnownLimit(isMusic: true), _upTo(320000));
    expect(ctx.speedTests, isEmpty);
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

      expect((await limit).measured, costlyBitrate);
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

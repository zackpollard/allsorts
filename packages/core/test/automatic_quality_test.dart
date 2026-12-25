import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'line_bench.dart';

const _mbit = 1000000;

extension on LineBench {
  Playback get playback => sut.playback;

  /// The limits the server was asked for, one after another, in Mbit/s.
  List<double> get asked => [
    for (final request in server.requests)
      if (request.uri.path.endsWith('/PlaybackInfo'))
        ((request.body! as Map<String, Object?>)['MaxStreamingBitrate']! as int) / _mbit,
  ];

  /// The conversions the server was told to end.
  List<String?> get ended => [
    for (final request in server.requests)
      if (request.uri.path == '/Videos/ActiveEncodings') request.uri.queryParameters['playSessionId'],
  ];

  Iterable<ApiRequest> get speedTests =>
      server.requests.where((request) => request.uri.path == '/Playback/BitrateTest');

  /// What the server was told when something began.
  int get reportedStarts => server.requests.where((request) => request.uri.path == '/Sessions/Playing').length;
}

void main() {
  group('a film on mobile data', () {
    test('never stops when the line gets slow, and nobody sees the quality change', () async {
      final sut = LineBench(lines['gets slow after 2 minutes']!, bitrate: 20 * _mbit);

      final report = await sut.watch(minutes: 5);

      expect((report.stops, report.changing), (0, 0));
      expect(sut.asked, [3, 8, 1.5]);
      expect(sut.reportedStarts, 1);
      expect(sut.speedTests, isEmpty);
    });

    test('gets better when the line does, and takes no more than 8 Mbit/s of it', () async {
      final sut = LineBench(lines['fast']!, bitrate: 20 * _mbit);

      final report = await sut.watch(minutes: 3);

      expect(sut.asked, [3, 8]);
      expect((report.stops, report.changes), (0, 1));
    });

    test('keeps its quality through a tunnel', () async {
      final sut = LineBench(lines['a tunnel of 20 seconds']!, bitrate: 20 * _mbit);
      var before = 0;

      final report = await sut.watch(minutes: 3, onStep: (second) => second < 100 ? before = sut.asked.length : null);

      expect(report.stops, 0);
      expect(sut.asked.skip(before).where((limit) => limit < sut.asked[before - 1]), isEmpty);
    });

    test(
      'waits for the end of a tunnel that is longer than what was there, and loses nothing of what comes then',
      () async {
        final sut = LineBench(lines['a tunnel soon after the start']!, network: NetworkKind.free);

        final report = await sut.watch(minutes: 1);

        expect((report.stops, report.changes), (1, 0));
        expect(sut.reportedStarts, 1);
      },
    );

    test('does not go to and fro with the line', () async {
      final report = await LineBench(lines['to and fro every minute']!, bitrate: 20 * _mbit).watch();

      expect(report.stops, 0);
      expect(report.changes, lessThanOrEqualTo(3));
    });

    test('has the server end what nobody needs any more', () async {
      final sut = LineBench(lines['fast']!, bitrate: 20 * _mbit);

      await sut.watch(minutes: 2);

      expect(sut.ended, ['session1', 'session2']);
    });

    test('goes on with another player where that has to be opened again for it, and that is soon there', () async {
      final sut = LineBench(lines['gets slow after 2 minutes']!, bitrate: 20 * _mbit, player: BenchPlayer.computer);

      final report = await sut.watch(minutes: 5);

      expect((report.stops, report.changes), (0, 1));
      expect(report.changing, lessThan(3.5));
      expect(sut.reportedStarts, 2);
      expect(sut.ended, ['session1', 'session2']);
    });

    test('comes as it is to someone for whom the server converts nothing', () async {
      final sut = LineBench(lines['fast']!, canConvert: false);
      sut.profile.user.value = UserDto({'Policy': UserPolicy.of(enableVideoPlaybackTranscoding: false).json});

      final report = await sut.watch(
        minutes: 1,
        onStep: (second) => second == 30 ? unawaited(sut.sut.setQuality(Quality.automatic)) : null,
      );

      expect(report.bitrate, closeTo(8, 0.1));
      expect(sut.asked, everyElement(qualitySteps.first / _mbit));
    });

    test('goes on as it is when the server has no other quality of it', () async {
      final sut = LineBench(
        lines['gets slow after 2 minutes']!,
        bitrate: 10 * _mbit,
        network: NetworkKind.free,
        canConvert: false,
        chosen: const {'max_bitrate_away': 'automatic', 'max_bitrate': 'automatic'},
        isAtHome: true,
      );

      final report = await sut.watch(minutes: 3);

      expect(report.changes, 0);
      expect(sut.asked.first, qualitySteps.first / _mbit);
      expect(sut.asked, hasLength(2));
    });

    test('stays the file itself for someone who chose that', () async {
      final sut = LineBench(lines['gets slow after 2 minutes']!, bitrate: 6 * _mbit);

      await sut.watch(
        minutes: 3,
        onStep: (second) => second == 5 ? unawaited(sut.sut.selectDelivery(Delivery.original)) : null,
      );

      expect(sut.asked, [3, 3]);
      expect(sut.playback.chosenDelivery, Delivery.original);
    });

    test('says so when the file that somebody chose has to give way in the end', () async {
      final sut = LineBench((second) => second < 60 ? 12 : 0.5, bitrate: 6 * _mbit);
      final notices = <PlaybackNotice>[];
      sut.playback.notices.listen(notices.add);

      await sut.watch(
        minutes: 4,
        onStep: (second) => second == 5 ? unawaited(sut.sut.selectDelivery(Delivery.original)) : null,
      );

      expect(sut.asked.last, lessThan(3));
      expect(notices, contains(PlaybackNotice.qualityLowered));
    });

    test('goes on with the quality it had when somebody jumps', () async {
      final sut = LineBench(lines['fast']!, bitrate: 20 * _mbit);

      final report = await sut.watch(
        minutes: 3,
        onStep: (second) => second == 90 ? unawaited(sut.sut.seekTo(const Duration(minutes: 10))) : null,
      );

      expect(sut.asked, [3, 8]);
      expect(report.changes, 1);
    });

    test('is followed by one that begins with what the line has shown', () async {
      final sut = LineBench(lines['fast']!, bitrate: 20 * _mbit, length: 90);

      await sut.watch(minutes: 3);

      expect(sut.asked, [3, 8, 8]);
      expect(sut.speedTests, isEmpty);
    });
  });

  group('a film that goes on along another line', () {
    test('that costs something as well, gets better with it', () async {
      final sut = LineBench((second) => second < 60 ? 5 : 40, bitrate: 20 * _mbit);

      final report = await sut.watch(
        minutes: 5,
        onStep: (second) => second == 50 ? sut.leaveFor(NetworkKind.costly) : null,
      );

      expect(sut.asked, [3, 6, 8]);
      expect((report.stops, report.changing), (0, 0));
    });

    test('that gets slow, never stops', () async {
      final sut = LineBench(lines['gets slow after 2 minutes']!, bitrate: 20 * _mbit);

      final report = await sut.watch(
        minutes: 5,
        onStep: (second) => second == 90 ? sut.leaveFor(NetworkKind.costly) : null,
      );

      expect(sut.asked, [3, 8, 1.5]);
      expect((report.stops, report.changing), (0, 0));
    });

    test('that is as slow, stays as it is', () async {
      final sut = LineBench((_) => 1.8, bitrate: 20 * _mbit);
      var before = 0;

      await sut.watch(
        minutes: 3,
        onStep: (second) {
          if (second == 100) {
            before = sut.asked.length;
            sut.leaveFor(NetworkKind.costly);
          }
        },
      );

      expect(sut.asked, hasLength(before));
      expect(sut.asked.last, 1.5);
    });

    test('and that nobody has tried out, gets less before it stops', () async {
      final sut = LineBench(lines['gets slow after 2 minutes']!, bitrate: 20 * _mbit, network: NetworkKind.free);

      final report = await sut.watch(
        minutes: 5,
        onStep: (second) => second == 90 ? sut.leaveFor(NetworkKind.free) : null,
      );

      expect(sut.asked.last, 1.5);
      expect((report.stops, report.changing), (0, 0));
    });

    for (final (what, player) in [
      ('is opened again', BenchPlayer.computer),
      ('goes over by itself', BenchPlayer.android),
    ]) {
      test('at home it was as it is, and gets less before it stops with a player that $what', () async {
        final sut = LineBench(
          lines['gets slow after 2 minutes']!,
          bitrate: 5 * _mbit ~/ 2,
          network: NetworkKind.free,
          isAtHome: true,
          player: player,
        );

        final report = await sut.watch(
          minutes: 5,
          onStep: (second) => second == 60 ? sut.leaveFor(NetworkKind.costly) : null,
        );

        expect(sut.asked, [qualitySteps.first / _mbit, 1.5]);
        expect((report.stops, report.changes), (0, 1));
      });
    }

    test('stays as it is for someone for whom the server converts nothing', () async {
      final sut = LineBench(lines['fast']!, network: NetworkKind.free, isAtHome: true, canConvert: false);
      sut.profile.user.value = UserDto({'Policy': UserPolicy.of(enableVideoPlaybackTranscoding: false).json});

      final report = await sut.watch(
        minutes: 2,
        onStep: (second) => second == 60 ? sut.leaveFor(NetworkKind.costly) : null,
      );

      expect(sut.asked, [qualitySteps.first / _mbit]);
      expect((report.stops, report.changes, sut.reportedStarts), (0, 0, 1));
    });
  });

  test('a file below what mobile data may take comes as it is after a while, which is seen once', () async {
    final sut = LineBench(lines['fast']!, bitrate: 9 * _mbit ~/ 2);

    final report = await sut.watch(minutes: 6);

    expect(sut.asked, [3, 4.5]);
    expect(sut.playback.state.value.method, PlayMethod.directPlay);
    expect((report.stops, report.changes), (0, 1));
    expect(report.changing, lessThan(3.5));
  });

  test('a number that somebody chose stays, whatever the line carries', () async {
    final sut = LineBench(lines['fast']!, bitrate: 20 * _mbit, chosen: const {'max_bitrate_costly': '1500000'});

    await sut.watch(minutes: 3);

    expect(sut.asked, [1.5]);
    expect(sut.playback.lineSpeed.value, isNull);
  });

  test('at home a film comes as it is, and nothing is judged', () async {
    final sut = LineBench(lines['fast']!, bitrate: 20 * _mbit, network: NetworkKind.free, isAtHome: true);

    final report = await sut.watch(minutes: 2);

    expect(sut.asked, [qualitySteps.first / _mbit]);
    expect(report.changes, 0);
    expect(report.bitrate, closeTo(20, 0.01));
    expect(sut.playback.lineSpeed.value, isNull);
  });

  test('away on a free network a film as it is gets less before it stops', () async {
    final sut = LineBench(lines['gets slow after 2 minutes']!, bitrate: 6 * _mbit, network: NetworkKind.free);

    final report = await sut.watch(minutes: 5);

    expect((report.stops, report.changes), (0, 1));
    expect(report.changing, lessThan(3.5));
    expect(sut.asked.skip(1), [1.5]);
  });

  group('a song on mobile data', () {
    test('from a CD comes as it is', () async {
      final sut = LineBench(lines['slow']!, bitrate: 1 * _mbit, isSong: true, length: 240);

      final report = await sut.watch(minutes: 3);

      expect((report.stops, report.changes), (0, 0));
      expect(report.bitrate, closeTo(1, 0.01));
    });

    test('that needs more than that gets less, and never better before it is over', () async {
      final sut = LineBench((second) => second < 60 ? 0.6 : 20, bitrate: 4 * _mbit, isSong: true, length: 150);

      final report = await sut.watch(minutes: 4);

      expect(sut.asked.first, mostCostlyMusicBitrate / _mbit);
      expect(sut.asked.sublist(1, sut.asked.length - 1), everyElement(lessThan(0.6)));
      expect(sut.asked.last, greaterThan(1));
      expect(report.changes, greaterThan(0));
    });
  });

  test('songs as they are show nothing about what mobile data could carry', () async {
    final sut = LineBench(lines['fast']!, bitrate: 128000, isSong: true, length: 240);

    await sut.watch(minutes: 2);

    expect((await sut.connection.getLimit()).measured, costlyBitrate);
    expect((await sut.connection.getLimit(isMusic: true)).measured, mostCostlyMusicBitrate);
  });

  test('the sound of a film plays through on a line that carries nothing else', () async {
    final sut = LineBench((_) => 0.4, bitrate: 20 * _mbit, isSoundAlone: true);

    final report = await sut.watch(minutes: 5);

    expect((report.stops, report.changes), (0, 0));
    expect(report.bitrate, closeTo(soundAloneBitrate / _mbit, 0.01));
    expect(sut.asked, isEmpty);
  });
}

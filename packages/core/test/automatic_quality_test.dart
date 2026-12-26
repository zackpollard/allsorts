import 'dart:async';
import 'dart:math';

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
      expect(report.changing, lessThan(1));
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

  group('on a TV, whose player is opened again and begins every list at its beginning', () {
    LineBench newSut(
      LineShape shape, {
      required double bitrate,
      double length = 1200,
      double? work,
      double Function(double second) findClock = countFromList,
      bool isListWhole = false,
    }) => LineBench(
      shape,
      findClock: findClock,
      isListWhole: isListWhole,
      bitrate: (bitrate * _mbit).round(),
      length: length,
      work: work,
      player: BenchPlayer.samsung,
      network: NetworkKind.free,
      isAtHome: true,
      chosen: const {'max_bitrate': 'automatic'},
    );

    /// Fast for long enough to fill the player, and then as fast as told.
    LineShape slowTo(double speed) =>
        (second) => second < 40 ? 300 : speed;

    // The first two are the films and lines that were tried on a TV, where the picture was gone for 17 to 36 seconds.
    for (final (what, film, speed, length, work) in [
      ('a film in 1080p that gets half of what it needs', 6.5, 3.5, 1200.0, null),
      ('a film in 4K that gets a third', 26.0, 10.0, 1200.0, null),
      ('a film in 4K, from a server that is busy with other things', 26.0, 10.0, 1200.0, 12.0),
      ('a film of two hours, whose list of pieces is large', 8.0, 3.5, 7200.0, null),
      ('a film that gets a little too little', 8.0, 7.0, 1200.0, null),
      ('a film that gets next to nothing', 10.0, 1.8, 1200.0, null),
    ]) {
      test('$what goes over to less of it within three seconds', () async {
        final sut = newSut(slowTo(speed), bitrate: film, length: length, work: work);

        final report = await sut.watch(minutes: 5);

        expect((report.stops, report.changes), (0, 1));
        expect(report.changing, lessThan(3));
        expect(sut.asked.last, lessThan(speed));
      });
    }

    test(
      'a picture that stands still waits for the other quality, because the server would only begin again',
      () async {
        final sut = newSut(slowTo(1), bitrate: 26, work: 25);

        final report = await sut.watch(minutes: 5);

        expect((report.stops, report.changes), (0, 1));
        expect(report.changing, inInclusiveRange(stallLimit.inSeconds, stallLimit.inSeconds * 2));
        expect(sut.asked, hasLength(2));
      },
    );

    test('a piece that takes too much room is not fetched beforehand', () async {
      final sut = newSut(slowTo(100), bitrate: 115);
      var others = 0;

      final report = await sut.watch(minutes: 2, onStep: (_) => others = max(others, sut.relay.here));

      expect((sut.asked.last, others), (80, 0));
      expect((report.stops, report.changes), (0, 1));
      expect(report.changing, lessThan(4));
    });

    test('a film that the server converts by then goes over once more', () async {
      final sut = newSut((second) => second < 40 ? 90 : (second < 150 ? 5 : 2), bitrate: 10);

      final report = await sut.watch(minutes: 5);

      expect(sut.asked.skip(1), [3, 1.5]);
      expect((report.stops, report.changes), (0, 2));
      expect(report.changing, lessThan(3));
    });

    for (final (what, pace, changes) in [
      ('gets better again once the line does', 4.0, 2),
      ('is left alone while the server is only just ahead of it', 1.0, 1),
    ]) {
      test('a film $what', () async {
        final sut = newSut((second) => second < 40 || second > 150 ? 90 : 5, bitrate: 10, length: 3000);

        final report = await sut.watch(
          minutes: 9,
          onStep: (second) => sut.server.pace = second > 100 ? pace : sut.server.pace,
        );

        expect(report.changes, changes);
      });
    }

    for (final (share, speed) in [(0.5, 5.0), (0.6, 5.5)]) {
      test('scenes that need $share of what they may have stay as they are on a line of $speed', () async {
        final sut = newSut((second) => second < 40 ? 100 : (second < 100 ? 7.5 : speed), bitrate: 26)
          ..findShare = (_) => share;

        final report = await sut.watch(minutes: 8);

        expect(sut.asked.skip(1), [6]);
        expect((report.stops, report.changes), (0, 1));
      });
    }

    for (final speed in [3.0, 6.0]) {
      test('a better quality does not come when the line falls to $speed before it is there', () async {
        var falls = double.infinity;
        final sut = newSut(
          (second) => second < 40 ? 100 : (second < 150 ? 10 : (second < falls ? 30 : speed)),
          bitrate: 26,
          length: 3000,
        );

        final report = await sut.watch(
          minutes: 10,
          onStep: (second) => falls = sut.asked.last == 20 ? min(falls, second + 1.6) : falls,
        );

        expect((report.stops, report.changes), (0, 2));
        expect(report.changing, lessThan(4));
      });
    }

    test('a film gets better again once the server is done with it and says nothing more', () async {
      final sut = newSut((second) => second < 40 || second > 150 ? 90 : 5, bitrate: 10, length: 1100);

      await sut.watch(minutes: 7);

      expect(sut.asked.skip(1), [3, 10]);
    });

    test('nothing changes on a good line', () async {
      final sut = newSut((_) => 60, bitrate: 26);

      final report = await sut.watch(minutes: 5);

      expect((report.stops, report.changes), (0, 0));
      expect(sut.asked, hasLength(1));
    });

    test('nothing changes when the line is good again before the other quality is ready', () async {
      final sut = newSut((second) => second >= 40 && second < 64 ? 3 : 90, bitrate: 10, work: 12);

      final report = await sut.watch(minutes: 3);

      expect(sut.asked, hasLength(2));
      expect(sut.ended, ['session2']);
      expect((report.stops, report.changes), (0, 0));
    });

    test('gaps that came to nothing do not keep the film from getting better again', () async {
      final gaps = [
        for (final from in [40, 120, 200]) (from, from + 24),
      ];
      final sut = newSut(
        (second) =>
            gaps.any((gap) => second >= gap.$1 && second < gap.$2) ? 3 : (second >= 300 && second < 400 ? 5 : 90),
        bitrate: 10,
        length: 3000,
        work: 12,
      );

      final report = await sut.watch(minutes: 12);

      expect(sut.asked.last, 10);
      expect((report.stops, report.changes), (0, 2));
    });

    test('nothing changes for as long as the server does not hand out the other quality', () async {
      final sut = newSut((second) => second >= 40 && second < 64 ? 4 : 90, bitrate: 10)..relay.isBroken = true;

      final report = await sut.watch(minutes: 3);

      expect(sut.asked, hasLength(2));
      expect((report.stops, report.changes), (0, 0));
    });

    test('a jump plays on from there, in the quality it has by then', () async {
      final sut = newSut(slowTo(3.5), bitrate: 6.5);
      final places = <Duration>[];

      final report = await sut.watch(
        minutes: 4,
        onStep: (second) {
          if (second == 150) {
            unawaited(sut.sut.seekTo(const Duration(seconds: 30)));
          }
          if (second == 170) {
            places.add(sut.playback.position.value);
          }
        },
      );

      expect(places.single.inSeconds, inInclusiveRange(38, 50));
      expect((sut.asked.length, report.changes), (2, 1));
    });

    /// How many seconds a jump takes after 150 of them, long after the quality has changed.
    Future<double> measureJump(LineBench sut, {required int to, double minutes = 2.8, double? closing}) async {
      var took = 0.0;
      await sut.watch(
        minutes: minutes,
        onStep: (second) {
          if (second == 150) {
            sut.closing = closing ?? sut.closing;
            unawaited(sut.sut.seekTo(Duration(seconds: to)));
          } else if (second > 150 && sut.playback.isSeeking.value) {
            took = second - 150;
          }
        },
      );
      expect(sut.asked, hasLength(2));
      expect(sut.logger.notes, isNot(contains('Seek got stuck')));
      expect(sut.playback.state.value.problem, isNull);
      return took;
    }

    for (final speed in [3.5, 60.0]) {
      for (final (where, to) in [
        ('far ahead', 400),
        ('ahead', 170),
        ('back', 100),
        ('back to before the quality changed', 30),
      ]) {
        test('a jump $where on a line of $speed takes no longer than in the list of the whole film', () async {
          double shape(double second) => second < 40 ? 300 : (second < 145 ? 3.5 : speed);

          final took = await measureJump(newSut(shape, bitrate: 6.5), to: to);

          final before = await measureJump(newSut(shape, bitrate: 6.5, isListWhole: true), to: to);
          expect(took, lessThan(before + 0.3));
        });
      }
    }

    test('a jump ahead closes nothing, so a player that is slow to close costs nothing', () async {
      final sut = newSut(slowTo(3.5), bitrate: 6.5);

      expect(await measureJump(sut, to: 170, closing: 25), lessThan(5));
    });

    test('a jump that waits for a player to close is not stuck', () async {
      final sut = newSut(slowTo(3.5), bitrate: 6.5);

      expect(await measureJump(sut, to: 30, minutes: 3.5, closing: 35), inInclusiveRange(35, 45));
      expect(sut.players, 1);
    });

    test('a film goes on where it was when the player counts in the time of the film as soon as it plays', () async {
      final sut = newSut(slowTo(3.5), bitrate: 6.5, findClock: (begins) => begins);
      final places = <int>[];

      final report = await sut.watch(
        minutes: 5,
        onStep: (second) => second % 200 == 40 ? places.add(sut.playback.position.value.inSeconds) : null,
      );

      expect((report.stops, report.changes), (0, 1));
      expect(places.last - places.first, inInclusiveRange(196, 200));
    });

    test('a film is not sent back when nobody knows what the player counts from', () async {
      final sut = newSut(slowTo(3.5), bitrate: 6.5, findClock: (_) => 10);

      final report = await sut.watch(minutes: 5);

      expect((report.stops, report.changes), (0, 1));
    });

    test('away from home a film goes over in time as well', () async {
      final sut = LineBench(
        lines['gets slow after 2 minutes']!,
        bitrate: 8 * _mbit,
        player: BenchPlayer.samsung,
        network: NetworkKind.free,
      );

      final report = await sut.watch();

      expect(report.stopped + report.changing, lessThan(3));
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

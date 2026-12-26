import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:test/test.dart';

import 'fake_folder.dart';
import 'fake_pieces.dart';
import 'fake_time.dart';
import 'fakes.dart';

void main() {
  late MemoryFolder folder;
  late FakeFilm film;
  late FakeConversions source;
  late FakeTime time;
  late MemoryLogger logger;
  late List<FetchReport> reports;
  var isCostly = false;

  setUp(() {
    folder = MemoryFolder();
    film = FakeFilm();
    source = FakeConversions(film);
    time = FakeTime();
    logger = MemoryLogger();
    reports = [];
    isCostly = false;
  });

  PlainFetcher newFetcher() =>
      PlainFetcher(folder: folder, source: source, logger: logger, now: time.now, isLineCostly: () => isCostly)
        ..reports.listen(reports.add);

  FetchOrder order({
    String name = 'film',
    String token = 'me',
    int? about,
    String host = 'server',
    FetchLane lane = FetchLane.videos,
    int? originalSize,
  }) => FetchOrder(
    name: name,
    uri: Uri.parse(
      'http://$host/videos/1/master.m3u8?DeviceId=phone&MediaSourceId=1&VideoCodec=h264,hevc&AudioCodec=aac,ac3',
    ),
    authorization: token,
    lane: lane,
    isInPieces: true,
    about: about,
    original: originalSize == null ? null : (uri: Uri.parse('http://$host/items/1/file'), size: originalSize),
  );

  Future<void> want(PlainFetcher sut, List<FetchOrder> orders) async {
    await time.pass(const Duration(milliseconds: 1));
    await time.run(() => sut.want(orders));
    await pumpEventQueue(times: 500);
  }

  Future<void> untilItRests() async {
    while (reports.last.phase == FetchPhase.running) {
      await pumpEventQueue();
    }
  }

  void expectFilm() {
    expect(folder.files.keys, ['film']);
    expect(readSamples(folder.files['film']!), {1: film.samplesOf(1), 2: film.samplesOf(2)});
    expect(reports.last.phase, FetchPhase.done);
    expect(source.running, isEmpty);
    expect(logger.errors, isEmpty);
  }

  test('makes one file of the pieces, and tells the server that it is over', () async {
    await want(newFetcher(), [order()]);
    expectFilm();
    expect(source.pieces, [0, 1, 2, 3, 4, 5]);
    expect(source.told.single, startsWith('DELETE /Videos/ActiveEncodings?deviceId=phone&playSessionId=phone-'));
    expect(reports.last.received, folder.files['film']!.length);
  });

  // Its pictures are over before its sound, or the server has counted wrong.
  group('a film that is shorter than its list', () {
    Future<Map<int, List<Sample>>> fetch(FakeFilm shorter) async {
      source.film = film = shorter;
      await want(newFetcher(), [order()]);
      await untilItRests();
      expect(reports.last.phase, FetchPhase.done);
      return readSamples(folder.files['film']!);
    }

    test('keeps its end', () async {
      await fetch(FakeFilm(tail: 95));
      expectFilm();
    });

    for (final isRandom in [false, true]) {
      test('keeps its end when its picture is converted${isRandom ? ', and never twice the same' : ''}', () async {
        final {1: pictures, 2: sound} = await fetch(FakeFilm(tail: 95, findEarly: (from) => 0, isRandom: isRandom));
        expect([for (final picture in pictures) picture.time], [for (final picture in film.samplesOf(1)) picture.time]);
        expect(sound, film.samplesOf(2));
        // It is asked for what is not there, then whether it comes to the same end again.
        expect(source.pieces, [0, 1, 2, 3, 4, 5, 6, 4, 5, 6]);
      });
    }

    test('keeps its end when there is only sound', () async {
      expect(await fetch(FakeFilm(tail: 95, isSong: true)), {2: film.samplesOf(2)});
    });
  });

  group('a film whose length the server does not know', () {
    setUp(() => source.film = film = FakeFilm(isUntimed: true));

    Future<void> untilItIsOver() async {
      while (reports.last.phase == FetchPhase.running) {
        await time.pass(const Duration(seconds: 1));
        await pumpEventQueue();
      }
    }

    test('comes to its end, while the server is still at work on it', () async {
      await want(newFetcher(), [order(about: 100000)]);
      expect(source.pieces, [0, 1]);
      await time.pass(const Duration(seconds: 1));
      expect(source.pieces, [0, 1, 2, 3]);
      // Not that this is all of it.
      expect(reports.last.total, 100000);
      await untilItIsOver();
      expectFilm();
      expect(source.pieces, [0, 1, 2, 3, 4, 5]);
    });

    test('goes on after a break, once the server has come that far again', () async {
      for (final piece in [0, 1, 3, 5]) {
        folder.files.clear();
        source.breakAt = (piece: piece, after: 700);
        final sut = newFetcher();
        await want(sut, [order()]);
        await untilItIsOver();
        expect(reports.last.problem, FetchProblem.serverAway);

        source.breakAt = null;
        await time.run(sut.retry);
        await untilItIsOver();
        expectFilm();
      }
    });

    test('is not whole when the server makes no more of it', () async {
      source.hold = () {
        source.listedAtOnce = source.pieces.isEmpty ? 2 : 0;
        return null;
      };
      await want(newFetcher(), [order()]);
      await time.pass(fetchAnswerLimit - const Duration(seconds: 5));
      expect(reports.last.phase, FetchPhase.running);
      await time.pass(const Duration(seconds: 10));
      expect(reports.last.problem, FetchProblem.serverAway);
      expect(folder.files.keys, ['film.part']);
      expect(source.running, isEmpty);
    });

    test('is not waited for any more once nobody wants it', () async {
      final sut = newFetcher();
      await want(sut, [order()]);
      await want(sut, []);
      await time.pass(const Duration(seconds: 5));
      final asked = source.asked.length;
      expect(source.running, isEmpty);
      expect(folder.files, isEmpty);
      await time.pass(const Duration(seconds: 5));
      expect(source.asked, hasLength(asked));
    });
  });

  test('says how much there will be by how far it is', () async {
    source
      ..chunk = fetchBlockBytes
      ..hold = () => time.pass(fetchReportInterval);
    await want(newFetcher(), [order(about: 5)]);
    expect(reports.first.total, 5);
    final guesses = [for (final report in reports.skip(2)) report.total! / folder.files['film']!.length];
    expect(guesses, hasLength(film.pieceCount));
    expect(guesses, everyElement(inInclusiveRange(0.7, 1)));
  });

  group('after a break', () {
    final lengths = [for (var i = 0; i < 6; i++) FakeFilm().pieceAt(i).length];
    for (final (piece, after) in [
      for (final piece in [0, 1, 3, 5])
        for (final after in [0, 1, 20, 1500, lengths[piece] - 1]) (piece, after),
    ]) {
      test('in piece $piece after $after bytes it goes on', () async {
        source.breakAt = (piece: piece, after: after);
        await want(newFetcher(), [order()]);
        expect(reports.last.problem, FetchProblem.serverAway);
        expect(source.running, isEmpty);

        source
          ..breakAt = null
          ..pieces.clear();
        await time.pass(fetchFirstPause);
        await pumpEventQueue();
        expectFilm();
        // The one before tells where it goes on.
        expect(source.pieces.first, piece == 0 ? 0 : piece - 1);
      });
    }

    for (final (what, count, again) in [('a song begins anew', 6, 0), ('a long book goes on', 401, 399)]) {
      test('$what, because the server is not exact about sound alone', () async {
        source
          ..film = film = FakeFilm(isSong: true, pieceCount: count)
          ..breakAt = (piece: count - 1, after: 700);
        final sut = newFetcher();
        await want(sut, [order()]);
        await untilItRests();
        expect(reports.last.problem, FetchProblem.serverAway);
        source.breakAt = null;
        source.pieces.clear();
        await time.run(sut.retry);
        await untilItRests();
        expect(readSamples(folder.files['film']!), {2: film.samplesOf(2)});
        expect(source.pieces.first, again);
      });
    }

    // It only lists the pieces as they are where it knows at which pictures a video can be cut.
    for (final piece in [1, 3, 5]) {
      test('in piece $piece all of it comes, also in more pieces than the server has listed', () async {
        source
          ..film = film = FakeFilm(laterLength: 960)
          ..breakAt = (piece: piece, after: 700);
        final sut = newFetcher();
        await want(sut, [order()]);
        source.breakAt = null;
        await time.run(sut.retry);
        await untilItRests();
        expectFilm();
      });
    }

    test('it goes on after the app was ended, and ends what the server was doing then', () async {
      source
        ..breakAt = (piece: 3, after: 1000)
        ..isAway = false;
      await want(newFetcher(), [order()]);
      final part = folder.files['film.part']!;
      source.told.clear();

      folder.files['film.part'] = part;
      source.breakAt = null;
      await want(newFetcher(), [order()]);
      expectFilm();
      expect(source.told, hasLength(2));
      expect(source.told.toSet(), hasLength(2));
    });

    test('it goes on with another token and at another address', () async {
      source.breakAt = (piece: 3, after: 1000);
      final sut = newFetcher();
      await want(sut, [order()]);

      source
        ..breakAt = null
        ..pieces.clear();
      await want(sut, [order(token: 'new', host: 'elsewhere')]);
      expectFilm();
      expect(source.pieces.first, 2);
    });

    test('it goes on when the server has forgotten what it was doing', () async {
      var isFirst = true;
      source.hold = () {
        if (isFirst && source.pieces.lastOrNull == 3) {
          isFirst = false;
          source.forget();
        }
        return null;
      };
      await want(newFetcher(), [order()]);
      expect(isFirst, isFalse);
      expectFilm();
      expect(source.told, hasLength(2));
    });

    test('it begins again when the server converts in another way by now', () async {
      source.breakAt = (piece: 3, after: 1000);
      await want(newFetcher(), [order()]);

      film = source.film = FakeFilm(codec: 'avc1', seed: 4);
      source.breakAt = null;
      await want(newFetcher(), [order()]);
      expectFilm();
    });

    test('it begins again when what is there is no such file', () async {
      folder.files['film.part'] = bytesOf(500);
      await want(newFetcher(), [order()]);
      expectFilm();
    });

    for (final (what, size) in [('longer', 901), ('shorter', 899)]) {
      test('it does not go on when the server has a $what file by then', () async {
        source
          ..files['/items/1/file'] = bytesOf(900)
          ..breakAt = (piece: 3, after: 1000);
        final sut = newFetcher();
        await want(sut, [order(originalSize: 900)]);
        expect(reports.last.problem, FetchProblem.serverAway);

        source
          ..files['/items/1/file'] = bytesOf(size)
          ..breakAt = null;
        await time.run(sut.retry);
        await untilItRests();
        expect(reports.last.problem, FetchProblem.changed);
        expect(folder.files.keys, ['film.part']);
      });
    }

    test('it goes on while the server has the same file, or does not say', () async {
      for (final status in [200, 404]) {
        folder.files.clear();
        source
          ..files['/items/1/file'] = bytesOf(900)
          ..statuses['/items/1/file'] = status
          ..breakAt = (piece: 3, after: 1000);
        final sut = newFetcher();
        await want(sut, [order(originalSize: 900)]);
        source.breakAt = null;
        await time.run(sut.retry);
        await untilItRests();
        expectFilm();
      }
    });

    test('it is given up for now when nothing fits', () async {
      // It begins anew with every piece.
      source.hold = () {
        source.forget();
        return null;
      };
      await want(newFetcher(), [order()]);
      expect(reports.last.problem, FetchProblem.serverAway);
      expect(source.pieces.length, inInclusiveRange(pieceSearchLimit, 2 * pieceSearchLimit + 2));
      expect(folder.files.keys, ['film.part']);
      expect(source.running, isEmpty);
    });
  });

  // That is what someone gets who may not have sound converted any more, and it is silent then.
  group('sound that nobody asked for', () {
    test('is not taken along', () async {
      source.film = FakeFilm(soundKind: 0xa9);
      await want(newFetcher(), [order()]);
      expect(reports.last.problem, FetchProblem.notAllowed);
      expect(source.pieces, isEmpty);
      expect(source.running, isEmpty);
      expect(folder.files, isEmpty);
    });

    test('does not take the place of what was there before a break', () async {
      source.breakAt = (piece: 3, after: 1000);
      final sut = newFetcher();
      await want(sut, [order()]);
      final part = folder.files['film.part']!.length;

      source
        ..breakAt = null
        ..film = FakeFilm(soundKind: 0xa9);
      await time.run(sut.retry);
      await untilItRests();
      expect(reports.last.problem, FetchProblem.notAllowed);
      expect(folder.files['film.part'], hasLength(greaterThan(part ~/ 2)));

      source.film = film;
      await time.run(sut.retry);
      await untilItRests();
      expectFilm();
    });
  });

  for (final (codec, soundCodec) in [('avc1', 'ac-3'), ('hev1', 'mp4a')]) {
    test('takes a film that consists of $codec and $soundCodec', () async {
      source.film = film = FakeFilm(codec: codec, soundCodec: soundCodec);
      await want(newFetcher(), [order()]);
      expectFilm();
    });
  }

  group('the server', () {
    test('is told that somebody still wants more, until all is there', () async {
      source
        ..chunk = 1000
        ..hold = () => time.pass(const Duration(seconds: 5));
      await want(newFetcher(), [order()]);
      expectFilm();
      final pings = [...source.told.where((told) => told.startsWith('POST'))];
      expect(pings, hasLength(greaterThan(5)));
      expect(pings.toSet().single, startsWith('POST /Sessions/Playing/Ping?deviceId=phone&playSessionId=phone-'));

      final told = [...source.told];
      await time.pass(conversionPingInterval * 3);
      expect(source.told, told);
    });

    test('is told when nobody wants it any more', () async {
      final held = Completer<void>();
      source.hold = () => source.pieces.length == 2 ? held.future : null;
      final sut = newFetcher();
      await want(sut, [order()]);
      expect(source.running, hasLength(1));
      await want(sut, []);
      held.complete();
      await pumpEventQueue();
      expect(source.running, isEmpty);
      expect(folder.files, isEmpty);
    });

    group('that was away when someone took away what it was making', () {
      setUp(() async {
        source.hold = () {
          source.isAway = source.pieces.length == film.pieceCount;
          return null;
        };
        final sut = newFetcher();
        source.breakAt = (piece: film.pieceCount - 1, after: 700);
        await want(sut, [order()]);
        await want(sut, []);
        expect(source.running, hasLength(1));
        source.hold = null;
      });

      test('is told once it is back', () async {
        await time.pass(fetchFirstPause);
        expect(source.running, hasLength(1));
        source.isAway = false;
        await time.pass(fetchFirstPause * 2);
        expect(source.running, isEmpty);
        expect(folder.files, isEmpty);

        final told = [...source.told];
        await time.pass(const Duration(days: 2));
        expect(source.told, told);
      });

      test('is told by the next app too', () async {
        source.isAway = false;
        await want(newFetcher(), []);
        expect(source.running, isEmpty);
        expect(folder.files, isEmpty);
      });

      test('is not told any more after a day, when it has cleaned up by itself', () async {
        await time.pass(const Duration(days: 2));
        final told = [...source.told];
        source.isAway = false;
        await time.pass(const Duration(days: 1));
        expect(source.told, told);
        expect(folder.files, isEmpty);
      });
    });

    test('is told nothing about what it was never asked for', () async {
      source.isAway = true;
      await want(newFetcher(), [order()]);
      await time.pass(const Duration(hours: 3));
      expect(source.asked.length, greaterThan(5));
      expect(source.told, isEmpty);
      expect(folder.files, isEmpty);
    });

    test('that cannot be told is no reason to stop', () async {
      source.hold = () {
        source.isAway = source.pieces.length == film.pieceCount;
        return null;
      };
      await want(newFetcher(), [order()]);
      expect(reports.last.phase, FetchPhase.done);
      expect(logger.errors, isEmpty);
    });

    for (final (status, problem) in const [
      (401, FetchProblem.notAllowed),
      (404, FetchProblem.gone),
      (500, FetchProblem.serverAway),
    ]) {
      for (final path in ['master.m3u8', 'main.m3u8', 'hls1/main/-1.mp4', 'hls1/main/2.mp4']) {
        test('says $status for $path', () async {
          source.statuses['/videos/1/$path'] = status;
          await want(newFetcher(), [order()]);
          expect(reports.last.problem, problem);
          expect(folder.files.containsKey('film'), isFalse);
          expect(source.running, isEmpty);
        });
      }
    }

    test('says nothing any more', () async {
      final held = Completer<void>();
      source.hold = () => source.pieces.length == 2 ? held.future : null;
      await want(newFetcher(), [order()]);
      await time.pass(fetchSilenceLimit);
      expect(reports.last.problem, FetchProblem.serverAway);
      expect(source.running, isEmpty);
    });
  });

  test('the server is not asked at all while the line costs something, or there is no room', () async {
    isCostly = true;
    await want(newFetcher(), [order()]);
    expect(reports.last.problem, FetchProblem.costlyNetwork);

    isCostly = false;
    folder.space = roomToKeep + 100;
    await want(newFetcher(), [order(about: 101)]);
    expect(reports.last.problem, FetchProblem.noRoom);
    expect(source.asked, isEmpty);
  });

  test('waits when the line costs something by now', () async {
    source.hold = () {
      isCostly = source.pieces.length == 3;
      return null;
    };
    await want(newFetcher(), [order()]);
    expect(reports.last.problem, FetchProblem.costlyNetwork);
    expect(source.pieces, [0, 1, 2]);
    expect(source.running, isEmpty);
  });

  test('waits for room, and keeps what there is', () async {
    folder.space = roomToKeep + 20000;
    await want(newFetcher(), [order(about: 60000)]);
    expect(reports.last.problem, FetchProblem.noRoom);
    expect(source.pieces, isEmpty);

    // It turns out to be larger than was thought.
    await want(newFetcher(), [order(about: 100)]);
    expect(reports.last.problem, FetchProblem.noRoom);
    expect(source.pieces, isNotEmpty);

    folder.space = 2 * roomToKeep;
    await want(newFetcher(), [order(about: 100)]);
    expectFilm();
  });

  test('is begun where files go, and goes on where they go by now', () async {
    folder.otherSpace = 2 * roomToKeep;
    await want(newFetcher(), [order()]);
    expectFilm();
    expect(folder.elsewhere, hasLength(1));
  });

  test('the server converts one thing at a time, and what is short first', () async {
    var most = 0;
    source
      ..chunk = 1000
      ..hold = () {
        most = max(most, source.running.length);
        return null;
      };
    await want(newFetcher(), [
      for (final name in ['first', 'second']) order(name: name),
      for (final name in ['third', 'fourth']) order(name: name, lane: FetchLane.songs),
    ]);
    await untilItRests();
    expect(most, 1);
    final done = [
      for (final report in reports)
        if (report.phase == FetchPhase.done) report.name,
    ];
    expect(done, ['third', 'fourth', 'first', 'second']);
  });

  test('a file that is there is left alone', () async {
    folder.files['film'] = bytesOf(10);
    await want(newFetcher(), [order()]);
    expect(source.asked, isEmpty);
    expect(reports.last.phase, FetchPhase.done);
  });
}

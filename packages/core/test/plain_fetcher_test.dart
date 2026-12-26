import 'dart:async';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:test/test.dart';

import 'fake_folder.dart';
import 'fakes.dart';

void main() {
  late MemoryFolder folder;
  late FakeSource source;
  late HeldTimers timers;
  late MemoryLogger logger;
  late List<FetchReport> reports;
  late DateTime now;
  var isCostly = false;

  setUp(() {
    folder = MemoryFolder();
    source = FakeSource({'/film': bytesOf(1000)});
    timers = HeldTimers();
    logger = MemoryLogger();
    reports = [];
    now = DateTime(2026);
    isCostly = false;
  });

  PlainFetcher newFetcher() =>
      PlainFetcher(folder: folder, source: source, logger: logger, now: () => now, isLineCostly: () => isCostly)
        ..reports.listen(reports.add);

  FetchOrder order(
    String name, {
    int? size = 1000,
    String? path,
    FetchLane lane = FetchLane.videos,
    bool mayCost = false,
    bool isPaused = false,
    String authorization = 'me',
  }) => FetchOrder(
    name: name,
    uri: Uri.parse('http://server/${path ?? name}'),
    authorization: authorization,
    lane: lane,
    size: size,
    mayCost: mayCost,
    isPaused: isPaused,
  );

  Future<void> want(PlainFetcher sut, List<FetchOrder> orders) => timers.run(() async {
    await sut.want(orders);
    await pumpEventQueue();
  });

  Future<Map<String, FetchReport>> look(PlainFetcher sut) async => {
    for (final report in await sut.recall()) report.name: report,
  };

  group('fetching', () {
    test('puts a file there under its name once it is whole', () async {
      final sut = newFetcher();
      await want(sut, [order('film')]);

      expect(folder.files, {'film': bytesOf(1000)});
      expect(reports.map((report) => report.phase), [FetchPhase.running, FetchPhase.done]);
      expect(reports.last.received, 1000);
      expect(folder.log, containsAllInOrder(['append film.1000.part', 'rename film.1000.part']));
    });

    test('leaves alone what is there already', () async {
      folder.files['film'] = bytesOf(1000);
      await want(newFetcher(), [order('film')]);

      expect(source.asked, isEmpty);
      expect(reports.last.phase, FetchPhase.done);
    });

    test('writes a large file down in blocks and says how far it is', () async {
      final bytes = bytesOf(3 * fetchBlockBytes + 17);
      source
        ..files['/film'] = bytes
        ..chunk = 400 * 1024
        ..hold = () {
          now = now.add(const Duration(milliseconds: 200));
          return null;
        };
      await want(newFetcher(), [order('film', size: bytes.length)]);

      expect(folder.files['film'], bytes);
      expect(folder.log.where((entry) => entry.startsWith('append')).length, 3);
      final told = [for (final report in reports) report.received];
      expect(told, [0, 1228800, 2457600, bytes.length]);
    });

    test('takes a file whose length the server does not say', () async {
      source.isSilent = true;
      await want(newFetcher(), [order('film', size: null)]);
      expect(folder.files, {'film': bytesOf(1000)});
      expect(reports.last.total, isNull);
    });

    test('takes an empty file', () async {
      source.files['/film'] = Uint8List(0);
      source.isSilent = true;
      await want(newFetcher(), [order('film', size: null)]);
      expect(folder.files, {'film': isEmpty});
      expect(reports.last.phase, FetchPhase.done);
    });
  });

  group('a file that stopped', () {
    for (final at in [0, 1, 99, 100, 101, 500, 999]) {
      test('at byte $at goes on from there', () async {
        source.cutAfter = at;
        final sut = newFetcher();
        await want(sut, [order('film')]);
        expect(folder.files['film.1000.part']?.length ?? 0, at);
        expect((await look(sut))['film']!.problem, FetchProblem.serverAway);
        expect((await look(sut))['film']!.phase, FetchPhase.waiting);
        expect(folder.files.containsKey('film'), isFalse);

        source.cutAfter = null;
        await timers.elapse(fetchFirstPause);
        expect(source.asked, ['0 /film', '$at /film']);
        expect(folder.files, {'film': bytesOf(1000)});
      });

      test('at byte $at goes on after the app was ended', () async {
        source.cutAfter = at;
        await want(newFetcher(), [order('film')]);

        source.cutAfter = null;
        final sut = newFetcher();
        await want(sut, [order('film')]);
        expect(source.asked.last, '$at /film');
        expect(folder.files, {'film': bytesOf(1000)});
      });
    }

    test('after its last byte only gets its name', () async {
      folder.files['film.1000.part'] = bytesOf(1000);
      await want(newFetcher(), [order('film')]);
      expect(source.asked, isEmpty);
      expect(folder.files, {'film': bytesOf(1000)});
    });

    test('begins again when the server sends all of it', () async {
      folder.files['film.1000.part'] = bytesOf(300);
      source.isWhole = true;
      await want(newFetcher(), [order('film')]);
      expect(source.asked, ['300 /film']);
      expect(folder.files, {'film': bytesOf(1000)});
    });

    test('begins again when nobody knows how long it should be', () async {
      folder.files['film.part'] = bytesOf(300, seed: 9);
      await want(newFetcher(), [order('film', size: null)]);
      expect(source.asked, ['0 /film']);
      expect(folder.files, {'film': bytesOf(1000)});
    });

    test('begins again when more of it is there than there can be', () async {
      folder.files['film.1000.part'] = bytesOf(1200);
      await want(newFetcher(), [order('film')]);
      expect(source.asked, ['0 /film']);
      expect(folder.files, {'film': bytesOf(1000)});
    });

    test('is tried again after pauses that grow, and only for as long as nothing comes', () async {
      expect(
        [for (var tries = 1; tries <= 9; tries++) fetchPause(tries).inSeconds],
        [30, 60, 120, 240, 480, 960, 1920, 3600, 3600],
      );
      expect(fetchPause(500), fetchLongestPause);

      source.isAway = true;
      final sut = newFetcher();
      await want(sut, [order('film')]);
      expect(timers.delays, [const Duration(seconds: 30)]);
      await timers.elapse(const Duration(seconds: 30));
      expect(timers.delays, [const Duration(seconds: 60)]);
      expect(source.asked, hasLength(2));

      source
        ..isAway = false
        ..cutAfter = 10;
      await timers.elapse(const Duration(seconds: 60));
      expect(folder.files['film.1000.part'], hasLength(10));
      expect(timers.delays, [const Duration(seconds: 30)]);
    });

    test('goes on after a server that says nothing any more', () async {
      final held = Completer<void>();
      source.hold = () => held.future;
      final sut = newFetcher();
      await want(sut, [order('film')]);
      expect(reports.last.phase, FetchPhase.running);
      await timers.elapse(fetchSilenceLimit);
      expect(reports.last.problem, FetchProblem.serverAway);
    });

    test('is asked for again at once when someone says so', () async {
      source.isAway = true;
      final sut = newFetcher();
      await want(sut, [order('film')]);
      source.isAway = false;
      await timers.run(sut.retry);
      await pumpEventQueue();
      expect(folder.files, {'film': bytesOf(1000)});
      expect(timers.delays, isEmpty);
    });
  });

  group('a file that cannot be had', () {
    for (final (status, problem) in const [
      (401, FetchProblem.notAllowed),
      (403, FetchProblem.notAllowed),
      (400, FetchProblem.gone),
      (404, FetchProblem.gone),
    ]) {
      test('is given up after $status', () async {
        source.statuses['/film'] = status;
        final sut = newFetcher();
        await want(sut, [order('film')]);
        expect(reports.last.phase, FetchPhase.failed);
        expect(reports.last.problem, problem);
        expect(timers.delays, isEmpty);

        await want(sut, [order('film')]);
        expect(source.asked, hasLength(1));

        source.statuses.clear();
        await timers.run(sut.retry);
        await pumpEventQueue();
        expect(folder.files, {'film': bytesOf(1000)});
      });
    }

    test('is asked for again without the others when someone names it', () async {
      final sut = newFetcher();
      await want(sut, [order('film'), order('gone'), order('other')]);
      source.asked.clear();
      await timers.run(() => sut.retry(names: {'film', 'gone'}));
      await pumpEventQueue();
      expect(source.asked, ['0 /gone']);
    });

    test('waits while the server is only busy', () async {
      source.statuses['/film'] = 503;
      await want(newFetcher(), [order('film')]);
      expect(reports.last.phase, FetchPhase.waiting);
      expect(reports.last.problem, FetchProblem.serverAway);
    });

    test('says that the server has another one by now', () async {
      source.files['/film'] = bytesOf(1200);
      await want(newFetcher(), [order('film')]);
      expect(reports.last.problem, FetchProblem.changed);
      expect(folder.files, isEmpty);
    });

    test('says so too when it has become shorter than what is there', () async {
      folder.files['film.1000.part'] = bytesOf(900);
      source.files['/film'] = bytesOf(500);
      await want(newFetcher(), [order('film')]);
      expect(reports.last.problem, FetchProblem.changed);
    });

    test('says so when more comes than there should be and the server did not say how much', () async {
      source
        ..isSilent = true
        ..files['/film'] = bytesOf(1200);
      await want(newFetcher(), [order('film')]);
      expect(reports.last.problem, FetchProblem.changed);
      expect(folder.files.containsKey('film'), isFalse);
    });

    test('does not go on with the beginning of another file', () async {
      folder.files['film.1000.part'] = bytesOf(300);
      source.files['/film'] = bytesOf(1200, seed: 5);
      await want(newFetcher(), [order('film', size: 1200)]);
      expect(source.asked, ['0 /film']);
      expect(folder.files, {'film': bytesOf(1200, seed: 5)});
    });

    test('does not stop the others when the folder fails', () async {
      final sut = newFetcher();
      await want(sut, []);
      source.hold = () {
        folder.failure = Exception('card is out');
        return null;
      };
      await want(sut, [order('film')]);
      expect(reports.last.phase, FetchPhase.waiting);
      expect(logger.errors.single, contains('card is out'));
    });
  });

  group('room', () {
    test('is never used up', () async {
      folder.space = roomToKeep + 999;
      await want(newFetcher(), [order('film')]);
      expect(source.asked, isEmpty);
      expect(reports.last.problem, FetchProblem.noRoom);
      expect(reports.last.phase, FetchPhase.waiting);
    });

    test('is enough down to the last byte, counting what is there of the file', () async {
      folder
        ..files['film.1000.part'] = bytesOf(400)
        ..space = roomToKeep + 1000;
      await want(newFetcher(), [order('film')]);
      expect(folder.files, {'film': bytesOf(1000)});
    });

    test('that goes to others meanwhile stops a file, and is looked at only now and then', () async {
      final bytes = bytesOf(roomCheckBytes + 2 * fetchBlockBytes);
      source
        ..files['/film'] = bytes
        ..chunk = fetchBlockBytes;
      folder.space = roomToKeep + bytes.length;
      source.hold = () {
        folder.space -= 1;
        return null;
      };
      final sut = newFetcher();
      await want(sut, [order('film', size: bytes.length)]);
      expect((await look(sut))['film']!.problem, FetchProblem.noRoom);
      expect((await look(sut))['film']!.received, roomCheckBytes);
      // Once before it, once on the way, and then for another place.
      expect(folder.log.where((what) => what == 'room'), hasLength(3));
    });

    test('that is gone altogether is no reason to give up', () async {
      source.hold = () {
        folder.space = 0;
        return null;
      };
      final sut = newFetcher();
      await want(sut, [order('film')]);
      expect((await look(sut))['film']!.problem, FetchProblem.noRoom);
      expect((await look(sut))['film']!.phase, FetchPhase.waiting);
    });

    group('of a file that was begun where files no longer go', () {
      setUp(() => folder.files['film.1000.part'] = bytesOf(400));

      test('is that where it is', () async {
        folder
          ..space = roomToKeep + 1000
          ..otherSpace = 0;
        await want(newFetcher(), [order('film')]);
        expect(folder.files, {'film': bytesOf(1000)});
        expect(folder.elsewhere, isEmpty);
      });

      test('is found where they go by now, with what there is of it', () async {
        folder
          ..space = roomToKeep + 999
          ..otherSpace = roomToKeep + 1000;
        await want(newFetcher(), [order('film')]);
        expect(folder.files, {'film': bytesOf(1000)});
        expect(folder.elsewhere, {'film'});
        expect(source.asked, ['400 /film']);
      });

      test('is not taken where there is none for all of it', () async {
        folder
          ..space = roomToKeep + 999
          ..otherSpace = roomToKeep + 999;
        await want(newFetcher(), [order('film')]);
        expect(reports.last.problem, FetchProblem.noRoom);
        expect(folder.elsewhere, isEmpty);
      });

      test('is found there also when it is too large for where it is', () async {
        folder.appendFailure = const TooLargeForPlace();
        final sut = newFetcher();
        await want(sut, [order('film')]);
        expect(reports.last.problem, FetchProblem.tooLarge);

        folder.otherSpace = 2 * roomToKeep;
        await timers.run(sut.retry);
        await pumpEventQueue();
        expect(folder.files, {'film': bytesOf(1000)});
        expect(folder.elsewhere, {'film'});
      });
    });

    test('is left for a smaller one that comes later', () async {
      source.files['/small'] = bytesOf(100);
      folder.space = roomToKeep + 500;
      await want(newFetcher(), [order('film'), order('small', size: 100)]);
      expect(folder.files.keys, ['small']);
    });
  });

  group('a card', () {
    test('that is not there is waited for', () async {
      folder.isGone = true;
      final sut = newFetcher();
      await want(sut, [order('film')]);
      expect((reports.last.phase, reports.last.problem), (FetchPhase.waiting, FetchProblem.placeGone));
      expect(source.asked, isEmpty);

      folder.isGone = false;
      await timers.run(sut.retry);
      await pumpEventQueue();
      expect(folder.files, {'film': bytesOf(1000)});
    });

    test('that takes no file as large is not asked again', () async {
      folder.appendFailure = const TooLargeForPlace();
      await want(newFetcher(), [order('film')]);
      expect((reports.last.phase, reports.last.problem), (FetchPhase.failed, FetchProblem.tooLarge));
      expect(timers.delays, isEmpty);
    });
  });

  group('several files', () {
    test('come one after another when they are videos, in the order they are wanted in', () async {
      source.files.addAll({for (final name in 'abc'.split('')) '/$name': bytesOf(1000)});
      await want(newFetcher(), [order('b'), order('a'), order('c')]);
      expect(source.asked, ['0 /b', '0 /a', '0 /c']);
      expect(source.busiest, 1);
    });

    test('come three at a time when they are songs, and beside a video', () async {
      final held = Completer<void>();
      source.hold = () => held.future;
      final names = [for (var i = 0; i < 7; i++) 'song$i'];
      source.files.addAll({for (final name in names) '/$name': bytesOf(100)});
      await want(newFetcher(), [
        order('film'),
        for (final name in names) order(name, size: 100, lane: FetchLane.songs),
      ]);
      expect(source.asked, unorderedEquals(['0 /film', '0 /song0', '0 /song1', '0 /song2']));

      held.complete();
      await pumpEventQueue(times: 200);
      expect(folder.files.keys, unorderedEquals(['film', ...names]));
      expect(source.busiest, 4);
    });

    test('do not wait for one that rests', () async {
      source.files['/other'] = bytesOf(1000);
      source.statuses['/film'] = 500;
      await want(newFetcher(), [order('film'), order('other')]);
      expect(folder.files.keys, ['other']);
    });

    test('that are not wanted any more are stopped and thrown away', () async {
      final held = Completer<void>();
      source
        ..files['/other'] = bytesOf(1000)
        ..hold = (() => source.asked.length == 1 && folder.files.isEmpty ? null : held.future);
      source.cutAfter = 300;
      final sut = newFetcher();
      await want(sut, [order('film')]);
      expect(folder.files['film.1000.part'], hasLength(300));

      source.cutAfter = null;
      await want(sut, [order('other')]);
      expect(folder.files.containsKey('film.1000.part'), isFalse);

      await want(sut, []);
      held.complete();
      await pumpEventQueue();
      expect(folder.files, isEmpty);
      expect(source.openNow, 0);
      expect(reports.where((report) => report.name == 'other').map((report) => report.phase), [FetchPhase.running]);
    });

    test('are thrown away also when they were just about to be done', () async {
      final held = Completer<void>();
      folder.hold = (what) => what == 'rename' ? held.future : null;
      final sut = newFetcher();
      await want(sut, [order('film')]);
      expect(folder.log, contains('rename film.1000.part'));
      await want(sut, []);
      held.complete();
      await pumpEventQueue();
      expect(folder.files, isEmpty);
      expect(reports.map((report) => report.phase), isNot(contains(FetchPhase.done)));
    });

    test('are not taken for the next one of that name then', () async {
      final held = Completer<void>();
      folder.hold = (what) => what == 'rename' ? held.future : null;
      final sut = newFetcher();
      await want(sut, [order('film')]);
      source.files['/film'] = bytesOf(1200);
      await want(sut, [order('film', size: 1200)]);
      held.complete();
      await pumpEventQueue();
      expect(folder.files, {'film': bytesOf(1200)});
    });

    test('go on when others are added', () async {
      final held = Completer<void>();
      source
        ..files['/other'] = bytesOf(1000)
        ..hold = () => held.future;
      final sut = newFetcher();
      await want(sut, [order('film')]);
      await want(sut, [order('other'), order('film')]);
      held.complete();
      await pumpEventQueue();
      expect(source.asked, ['0 /film', '0 /other']);
      expect(folder.files, hasLength(2));
    });

    test('go on from where they were when only the way there has changed', () async {
      source.cutAfter = 400;
      final sut = newFetcher();
      await want(sut, [order('film')]);
      source.cutAfter = null;
      await want(sut, [order('film', authorization: 'me again')]);
      expect(source.asked, ['0 /film', '400 /film']);
      expect(folder.files, {'film': bytesOf(1000)});
    });

    test('that somebody has wait stop where they are, let others by and go on from there', () async {
      source
        ..files['/other'] = bytesOf(1000)
        ..hold = () => source.asked.contains('0 /other') ? null : Completer<void>().future;
      final sut = newFetcher();
      await want(sut, [order('film'), order('other')]);
      expect(source.asked, ['0 /film']);

      folder.files['film.1000.part'] = bytesOf(1000).sublist(0, 400);
      await want(sut, [order('film', isPaused: true), order('other')]);
      expect(source.asked, ['0 /film', '0 /other']);
      expect(folder.files.keys, unorderedEquals(['film.1000.part', 'other']));
      expect(
        (await look(sut))['film'],
        isA<FetchReport>().having((report) => report.phase, 'phase', FetchPhase.waiting),
      );
      await timers.run(sut.retry);
      await pumpEventQueue();
      expect(source.asked, hasLength(2));

      await want(sut, [order('film')]);
      expect(source.asked.last, '400 /film');
      expect(folder.files['film'], bytesOf(1000));
    });

    test('wait for the one with the same name that is being stopped', () async {
      final held = Completer<void>();
      source.hold = () => held.future;
      final sut = newFetcher();
      await want(sut, [order('film')]);
      source.files['/film'] = bytesOf(1200);
      source.hold = null;
      await want(sut, [order('film', size: 1200)]);
      held.complete();
      await pumpEventQueue();
      expect(folder.files, {'film': bytesOf(1200)});
    });

    test('are fetched again when they were thrown away since', () async {
      final sut = newFetcher();
      await want(sut, [order('film')]);
      await folder.delete('film');
      source.files['/film'] = Uint8List(1000);
      await want(sut, [order('film')]);
      expect(folder.files, {'film': Uint8List(1000)});
    });

    test('wait for what is thrown away when they are wanted again', () async {
      final gone = Completer<void>();
      final held = Completer<void>();
      var pieces = 0;
      source.hold = () => ++pieces == 2 ? held.future : null;
      folder.hold = (what) => what == 'delete' ? gone.future : null;
      final sut = newFetcher();
      await want(sut, [order('film')]);
      await want(sut, []);
      expect(folder.files['film.1000.part'], hasLength(100));

      await want(sut, [order('film')]);
      gone.complete();
      await pumpEventQueue();
      expect(folder.files, {'film': bytesOf(1000)});
      expect(source.asked, ['0 /film', '0 /film']);
      expect(reports.last.phase, FetchPhase.done);
    });

    test('say how much of them is there before their turn comes', () async {
      final held = Completer<void>();
      source.hold = () => held.future;
      folder.files['other.1000.part'] = bytesOf(700);
      final sut = newFetcher();
      await want(sut, [order('film'), order('other')]);
      expect((await look(sut))['other']!.received, 700);
      expect((await look(sut))['other']!.phase, FetchPhase.waiting);
      held.complete();
      await pumpEventQueue();
    });

    test('are asked for once when they are wanted twice at the same moment', () async {
      final sut = newFetcher();
      await timers.run(
        () => Future.wait([
          sut.want([order('film')]),
          sut.want([order('film')]),
        ]),
      );
      await pumpEventQueue();
      expect(source.asked, ['0 /film']);
    });
  });

  group('a line where every byte costs', () {
    test('is left alone', () async {
      isCostly = true;
      final sut = newFetcher();
      await want(sut, [order('film')]);
      expect(source.asked, isEmpty);
      expect((await look(sut))['film']!.problem, FetchProblem.costlyNetwork);

      isCostly = false;
      await timers.run(sut.retry);
      await pumpEventQueue();
      expect(folder.files, {'film': bytesOf(1000)});
    });

    for (final mayCost in [false, true]) {
      test('${mayCost ? 'does not stop' : 'stops'} a film that has begun on another one', () async {
        const pieces = 3;
        final film = bytesOf(pieces * fetchBlockBytes);
        source
          ..files['/film'] = film
          ..chunk = fetchBlockBytes
          ..hold = () async => isCostly = (folder.files['film.${film.length}.part']?.length ?? 0) > 0;
        final sut = newFetcher();
        await want(sut, [order('film', size: film.length, mayCost: mayCost)]);
        if (mayCost) {
          expect(folder.files, {'film': film});
          return;
        }

        expect(folder.files.values.single, hasLength(2 * fetchBlockBytes));
        expect(reports.last.problem, FetchProblem.costlyNetwork);

        source.hold = null;
        isCostly = false;
        await timers.run(sut.retry);
        await pumpEventQueue();
        expect(folder.files, {'film': film});
        expect(source.asked.last, '${2 * fetchBlockBytes} /film');
      });
    }

    test('is used for what may cost something', () async {
      isCostly = true;
      await want(newFetcher(), [order('film', mayCost: true)]);
      expect(folder.files, {'film': bytesOf(1000)});
    });
  });
}

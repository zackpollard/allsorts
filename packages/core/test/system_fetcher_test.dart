import 'dart:async';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fake_folder.dart';
import 'fakes.dart';

/// What a system has loaded, which outlives the app.
class _FakeLoader implements SystemLoader {
  _FakeLoader(this.files);

  final Map<String, Uint8List> files;

  /// The status for a path, instead of the file.
  final statuses = <String, int>{};

  /// Sends all of a file whatever it is asked for.
  bool isWhole = false;

  /// Everything it was told, such as `begin film.1000.0`.
  final log = <String>[];
  final underWay = <String, SystemLoad>{};
  final _over = <String, (LoadReport, Uint8List)>{};
  var _reports = StreamController<LoadReport>.broadcast(sync: true);

  Iterable<String> get kept => _over.keys;

  @override
  Stream<LoadReport> get reports => _reports.stream;

  @override
  Future<List<LoadReport>> recall() async => [
    for (final load in underWay.values) LoadReport(id: load.id, facts: load.facts),
    for (final (report, _) in _over.values) report,
  ];

  @override
  Future<void> begin(SystemLoad load) async {
    log.add('begin ${load.id}');
    underWay[load.id] = load;
  }

  @override
  Future<void> drop(String id) async {
    log.add('drop $id');
    underWay.remove(id);
    _over.remove(id);
  }

  @override
  Stream<List<int>> read(String id, {required int start}) async* {
    final bytes = _over[id]?.$2 ?? (throw const ServerUnreachable('It is gone'));
    for (var at = start; at < bytes.length; at += 90) {
      yield Uint8List.sublistView(bytes, at, (at + 90).clamp(at, bytes.length));
    }
  }

  /// The app that listened has been ended.
  void leave() => _reports = StreamController.broadcast(sync: true);

  void come(String id, int received, {int? statusCode = 206}) =>
      _reports.add(LoadReport(id: id, received: received, statusCode: statusCode));

  void lose(String id) {
    underWay.remove(id);
    _reports.add(LoadReport(id: id, phase: LoadPhase.lost));
  }

  /// All of it comes, also while no app listens.
  void finish(String id, {int? cutAfter}) {
    final load = underWay.remove(id)!;
    final file = files[load.uri.path];
    final status = statuses[load.uri.path] ?? (file == null ? 404 : (load.part == null || isWhole ? 200 : 206));
    final isGood = status < 300;
    final part = isWhole ? null : load.part;
    final bytes = isGood ? Uint8List.sublistView(file!, part?.start ?? 0, part?.end) : Uint8List(0);
    final come = cutAfter == null ? bytes : Uint8List.sublistView(bytes, 0, cutAfter);
    final report = LoadReport(
      id: id,
      phase: LoadPhase.over,
      received: come.length,
      statusCode: status,
      total: isGood ? file!.length : null,
    );
    _over[id] = (report, come);
    _reports.add(report);
  }
}

void main() {
  late MemoryFolder folder;
  late FakeSource source;
  late _FakeLoader loader;
  late HeldTimers timers;
  late MemoryLogger logger;
  late List<FetchReport> reports;
  var isCostly = false;

  setUp(() {
    isCostly = false;
    folder = MemoryFolder();
    final files = {'/film': bytesOf(1000), '/song': bytesOf(300, seed: 1), '/cover': bytesOf(50, seed: 2)};
    source = FakeSource(files);
    loader = _FakeLoader(files);
    timers = HeldTimers();
    logger = MemoryLogger();
    reports = [];
  });

  /// Portions of 400 bytes. A new one is the app after it was ended.
  SystemFetcher newFetcher({_FakeLoader? other, int portionBytes = 400}) {
    loader.leave();
    return timers.run(
      () => SystemFetcher(
        folder: folder,
        source: source,
        loader: other ?? loader,
        logger: logger,
        now: () => DateTime(2026),
        isLineCostly: () => isCostly,
        portionBytes: portionBytes,
      )..reports.listen(reports.add),
    );
  }

  FetchOrder order(
    String name, {
    int? size = 1000,
    FetchLane lane = FetchLane.videos,
    String host = 'server',
    String authorization = 'me',
    bool mayCost = false,
    bool isPaused = false,
    bool isInPieces = false,
  }) => FetchOrder(
    name: name,
    uri: Uri.parse('http://$host/$name'),
    authorization: authorization,
    lane: lane,
    size: size,
    mayCost: mayCost,
    isPaused: isPaused,
    isInPieces: isInPieces,
  );

  Future<void> want(SystemFetcher sut, List<FetchOrder> orders) => timers.run(() async {
    await sut.want(orders);
    await pumpEventQueue();
  });

  Future<void> finish(List<String> ids) => timers.run(() async {
    for (final id in ids) {
      loader.finish(id);
      await pumpEventQueue();
    }
  });

  Future<FetchReport> look(SystemFetcher sut, String name) async =>
      (await sut.recall()).singleWhere((report) => report.name == name);

  const film = ['film.1000.0', 'film.1000.400', 'film.1000.800'];

  group('loading', () {
    test('has the system load a file in portions, all of them ahead, and puts them together', () async {
      final sut = newFetcher();
      await want(sut, [order('film', mayCost: true)]);

      expect(loader.underWay.keys, film);
      expect(
        [for (final load in loader.underWay.values) load.part],
        [(start: 0, end: 400), (start: 400, end: 800), (start: 800, end: 1000)],
      );
      expect(loader.underWay.values.every((load) => load.mayCost && load.authorization == 'me'), isTrue);

      await finish(film);

      expect(folder.files, {'film': bytesOf(1000)});
      expect((reports.last.phase, reports.last.received), (FetchPhase.done, 1000));
      expect(loader.kept, isEmpty);
      expect(source.asked, isEmpty);
      expect(loader.log.where((what) => what.startsWith('begin')), hasLength(3));
    });

    test('loads a file whose length nobody knows at once', () async {
      final sut = newFetcher();
      await want(sut, [order('cover', size: null, lane: FetchLane.extras)]);

      expect(loader.underWay.values.single.part, isNull);

      await finish(['cover.all.0']);

      expect(folder.files, {'cover': bytesOf(50, seed: 2)});
      expect(loader.log, ['begin cover.all.0', 'drop cover.all.0']);
    });

    test('takes portions in their order, whichever comes first', () async {
      final sut = newFetcher();
      await want(sut, [order('film')]);

      await finish([...film.reversed]);

      expect(folder.files, {'film': bytesOf(1000)});
    });

    test('says how much there is, with what lies ahead', () async {
      final sut = newFetcher();
      await want(sut, [order('film')]);

      loader
        ..come('film.1000.0', 100)
        ..come('film.1000.400', 50);
      await pumpEventQueue();

      expect((reports.last.phase, reports.last.received, reports.last.total), (FetchPhase.running, 150, 1000));

      await finish(['film.1000.0']);

      expect((await look(sut, 'film')).received, 450);
    });

    test('leaves to the plain source what the server makes piece by piece', () async {
      await want(newFetcher(), [order('film', size: null, isInPieces: true)]);

      expect(loader.log, isEmpty);
      expect(source.asked, ['0 /film']);
    });

    test('leaves to the plain source what a server only sends whole', () async {
      loader.isWhole = true;
      final sut = newFetcher();
      await want(sut, [order('film')]);

      await finish(['film.1000.0']);

      expect(folder.files, {'film': bytesOf(1000)});
      expect(source.asked, ['0 /film']);
      expect([...loader.underWay.keys, ...loader.kept], isEmpty);
    });
  });

  group('going on', () {
    test('takes what has come while the app was ended', () async {
      await want(newFetcher(), [order('film'), order('song', size: 300, lane: FetchLane.songs)]);
      loader.leave();
      [...film, 'song.300.0'].forEach(loader.finish);
      loader.log.clear();

      await want(newFetcher(), [order('film'), order('song', size: 300, lane: FetchLane.songs)]);

      expect(folder.files, {'film': bytesOf(1000), 'song': bytesOf(300, seed: 1)});
      expect(loader.log.where((what) => what.startsWith('begin')), isEmpty);
    });

    test('goes on in the middle of a portion that was written down in part', () async {
      folder.files['film.1000.part'] = bytesOf(450);
      await want(newFetcher(), [order('film')]);

      expect(loader.underWay.keys, film.skip(1));

      await finish([...film.skip(1)]);

      expect(folder.files, {'film': bytesOf(1000)});
    });

    test('has a portion loaded anew for another address, and keeps those that are there', () async {
      final sut = newFetcher();
      await want(sut, [order('film')]);
      await finish([film[1]]);
      loader.log.clear();

      await want(sut, [order('film', host: 'away')]);

      expect(loader.underWay.keys, unorderedEquals([film[0], film[2]]));
      expect(loader.underWay.values.map((load) => load.uri.host).toSet(), {'away'});
      expect(loader.log, isNot(contains('drop ${film[1]}')));

      await finish([film[0], film[2]]);

      expect(folder.files, {'film': bytesOf(1000)});
    });

    test('does the same after the app was ended', () async {
      await want(newFetcher(), [order('film')]);

      await want(newFetcher(), [order('film', authorization: 'me again')]);

      expect(loader.underWay.values.map((load) => load.authorization).toSet(), {'me again'});
    });

    test('goes on with a portion that is still under way', () async {
      await want(newFetcher(), [order('film')]);
      loader.log.clear();

      await want(newFetcher(), [order('film')]);

      expect(loader.log, isEmpty);
    });

    test('throws away what nobody wants any more, also when another app had ordered it', () async {
      await want(newFetcher(), [order('film')]);
      loader
        ..leave()
        ..finish(film[0]);

      await want(newFetcher(), []);

      expect([...loader.underWay.keys, ...loader.kept], isEmpty);
    });

    test('has what is paused wait, and keeps what is there of it', () async {
      final sut = newFetcher();
      await want(sut, [order('film')]);
      await finish([film[1]]);

      await want(sut, [order('film', isPaused: true)]);

      expect(loader.underWay, isEmpty);
      expect(loader.kept, [film[1]]);

      await want(sut, [order('film')]);

      expect(loader.underWay.keys, unorderedEquals([film[0], film[2]]));
    });
  });

  group('where every byte costs', () {
    const portions = ['film.${3 * fetchBlockBytes}.0', 'film.${3 * fetchBlockBytes}.$fetchBlockBytes'];

    setUp(() => loader.files['/film'] = bytesOf(3 * fetchBlockBytes));

    SystemFetcher newCostly() => newFetcher(portionBytes: fetchBlockBytes);

    test('puts together what has come before, and waits with the rest', () async {
      final film = order('film', size: 3 * fetchBlockBytes);
      await want(newCostly(), [film]);
      loader.leave();
      portions.forEach(loader.finish);
      isCostly = true;

      final sut = newCostly();
      await want(sut, [film]);

      expect(folder.files.values.single, hasLength(2 * fetchBlockBytes));
      expect((await look(sut, 'film')).problem, FetchProblem.costlyNetwork);

      isCostly = false;
      await finish(['film.${3 * fetchBlockBytes}.${2 * fetchBlockBytes}']);
      await timers.run(sut.retry);
      await pumpEventQueue();
      expect(folder.files, {'film': bytesOf(3 * fetchBlockBytes)});
      expect(loader.kept, isEmpty);
    });

    test('hears of what has come only after it began to wait', () async {
      final sut = newCostly();
      isCostly = true;
      await want(sut, [order('film', size: 3 * fetchBlockBytes)]);
      expect((await look(sut, 'film')).problem, FetchProblem.costlyNetwork);

      await finish([portions.last]);
      expect(folder.files, isEmpty);

      await finish([portions.first]);
      expect(folder.files.values.single, hasLength(2 * fetchBlockBytes));
      expect((await look(sut, 'film')).problem, FetchProblem.costlyNetwork);
    });
  });

  group('trouble', () {
    for (final (status, problem) in [(403, FetchProblem.notAllowed), (404, FetchProblem.gone)]) {
      test('says why a server refuses with $status', () async {
        loader.statuses['/film'] = status;
        final sut = newFetcher();
        await want(sut, [order('film')]);

        await finish(film);

        final report = await look(sut, 'film');
        expect((report.phase, report.problem), (FetchPhase.failed, problem));
        expect(loader.log.where((what) => what == 'begin ${film[0]}'), hasLength(1));

        loader.statuses.clear();
        await timers.run(() => sut.retry());
        await pumpEventQueue();
        await finish([film[0]]);

        expect(loader.underWay.keys, film.skip(1));
      });
    }

    test('loads ahead again once a server that had refused everything answers', () async {
      loader.statuses['/film'] = 502;
      final sut = newFetcher();
      await want(sut, [order('film')]);
      await finish(film);
      expect((await look(sut, 'film')).problem, FetchProblem.serverAway);
      loader.log.clear();

      await timers.elapse(fetchFirstPause);
      expect(loader.underWay.keys, [film[0]]);

      await finish([film[0]]);
      expect(loader.log.where((what) => what.startsWith('begin')), ['begin ${film[0]}']);

      loader.statuses.clear();
      await timers.elapse(fetchFirstPause * 2);
      timers.run(() => loader.come(film[0], 100));
      await pumpEventQueue();
      expect(loader.underWay.keys, film);

      await finish(film);
      expect(folder.files, {'film': bytesOf(1000)});
    });

    test('loads ahead again what was refused while an earlier portion came', () async {
      final sut = newFetcher();
      await want(sut, [order('film')]);
      timers.run(() => loader.come(film[0], 100));
      loader.statuses['/film'] = 502;
      await finish(film.skip(1).toList());

      loader.statuses.clear();
      await finish([film[0]]);

      expect(loader.underWay.keys, film.skip(1));
    });

    test('begins again after a restart with what was refused before', () async {
      loader.statuses['/film'] = 502;
      await want(newFetcher(), [order('film')]);
      loader.leave();
      film.forEach(loader.finish);

      await want(newFetcher(), [order('film')]);

      expect(loader.underWay.keys, film);
    });

    test('begins again with what was refused once somebody has signed in anew', () async {
      loader.statuses['/film'] = 401;
      final sut = newFetcher();
      await want(sut, [order('film')]);
      await finish(film);

      await want(sut, [order('film', authorization: 'me again')]);

      expect(loader.underWay.keys, unorderedEquals(film));
      expect(loader.underWay.values.map((load) => load.authorization).toSet(), {'me again'});
    });

    test('says that the server has another file by now', () async {
      loader.files['/film'] = bytesOf(2000);
      final sut = newFetcher();
      await want(sut, [order('film')]);

      await finish([film[0]]);

      expect((await look(sut, 'film')).problem, FetchProblem.changed);
    });

    test('goes on by itself once something comes after a silence', () async {
      final sut = newFetcher();
      await want(sut, [order('film')]);
      await timers.elapse(fetchSilenceLimit);
      expect((await look(sut, 'film')).problem, FetchProblem.serverAway);
      loader.log.clear();

      loader.come(film[0], 100);
      await pumpEventQueue();
      expect((await look(sut, 'film')).phase, FetchPhase.running);
      expect(loader.log, isEmpty);
    });

    test('goes on as long as anything of the file comes, whatever the system begins with', () async {
      final sut = newFetcher();
      await want(sut, [order('film')]);
      await timers.elapse(fetchSilenceLimit);

      for (final received in [100, 200, 300]) {
        loader.come(film[2], received);
        await timers.elapse(fetchSilenceLimit * 0.7);
        expect((await look(sut, 'film')).phase, FetchPhase.running);
      }
      await finish([film[2], film[1], film[0]]);

      expect(folder.files, {'film': bytesOf(1000)});
    });

    test('hears why it is refused, also when other portions came first', () async {
      final sut = newFetcher();
      await want(sut, [order('film')]);
      await timers.elapse(fetchSilenceLimit);
      loader.come(film[1], 100);
      await pumpEventQueue();
      expect((await look(sut, 'film')).phase, FetchPhase.running);

      loader.statuses['/film'] = 403;
      await finish([film[0]]);
      expect((await look(sut, 'film')).problem, FetchProblem.serverAway);

      await timers.elapse(fetchFirstPause);
      await finish([film[0]]);
      expect((await look(sut, 'film')).problem, FetchProblem.notAllowed);
    });

    test('goes on where a system does not say how a file is answered while it comes', () async {
      final sut = newFetcher();
      await want(sut, [order('film')]);

      loader.come(film[0], 100, statusCode: null);
      await pumpEventQueue();
      expect((reports.last.phase, reports.last.received), (FetchPhase.running, 100));

      await finish(film);
      expect(folder.files, {'film': bytesOf(1000)});
    });

    test('tries a portion that the system gave up once its pause is over, and not before', () async {
      final sut = newFetcher();
      await want(sut, [order('film')]);

      timers.run(() => loader.lose(film[0]));
      await finish([film[1]]);
      expect((await look(sut, 'film')).problem, FetchProblem.serverAway);
      expect(loader.underWay.keys, [film[2]]);

      await timers.elapse(fetchFirstPause);
      await finish([film[2], film[0]]);
      expect(folder.files, {'film': bytesOf(1000)});
    });

    test('does not ask again and again for a portion that comes too short', () async {
      final sut = newFetcher();
      await want(sut, [order('film')]);

      timers.run(() => loader.finish(film[0], cutAfter: 30));
      await pumpEventQueue();
      await finish([film[1]]);

      expect((await look(sut, 'film')).problem, FetchProblem.serverAway);
      expect(folder.files.keys, isNot(contains('film')));
      expect(loader.log.where((what) => what == 'begin ${film[0]}'), hasLength(1));
    });

    test('loads a portion anew that has gone', () async {
      final sut = newFetcher();
      await want(sut, [order('film')]);
      await finish([film[1]]);
      loader._over.clear();

      await finish([film[0], film[2]]);
      expect((await look(sut, 'film')).problem, FetchProblem.serverAway);

      await timers.elapse(fetchFirstPause);
      await finish([film[1]]);
      expect(folder.files, {'film': bytesOf(1000)});
    });

    test('logs what the system refuses, and waits', () async {
      final sut = newFetcher(other: _BrokenLoader());
      await want(sut, [order('song', size: 300)]);

      expect((await look(sut, 'song')).problem, FetchProblem.serverAway);
      expect(logger.errors, isNotEmpty);
    });
  });

  group('ahead', () {
    test('loads no more than there is room for', () async {
      // The first is asked for in any case. After that there is room for one more.
      folder.space = roomToKeep + FetchLane.values.length * 400 + 800;
      await want(newFetcher(), [order('film')]);

      expect(loader.underWay.keys, film.take(2));
    });

    test('has room for what is on the device already', () async {
      await want(newFetcher(), [order('film')]);
      loader.leave();
      film.forEach(loader.finish);
      // Less than all of it would take.
      folder.space = roomToKeep + 999;

      await want(newFetcher(), [order('film')]);

      expect(folder.files, {'film': bytesOf(1000)});
    });

    test('gives the system only so many at once, and the next as they come', () async {
      final songs = [for (var i = 0; i < systemLoadLimit + 5; i++) order('song$i', size: 300, lane: FetchLane.songs)];
      for (final song in songs) {
        loader.files['/${song.name}'] = bytesOf(300);
      }
      final sut = newFetcher();
      await want(sut, songs);
      expect(loader.underWay, hasLength(systemLoadLimit));

      await finish(['song0.300.0', 'song1.300.0']);

      expect(loader.underWay, hasLength(systemLoadLimit));
      expect(loader.underWay.keys.last, 'song${systemLoadLimit + 1}.300.0');
    });
  });
}

class _BrokenLoader extends _FakeLoader {
  _BrokenLoader() : super(const {});

  @override
  Future<void> begin(SystemLoad load) async => throw Exception('no');
}

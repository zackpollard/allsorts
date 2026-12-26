import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_videohole/video_player_platform_interface.dart';

/// Players that take as long over a call as the test wants: until it takes the file away that is named after the call.
/// They are asked in isolates of their own, which share nothing but the disk with the test.
class _BusyPlayers extends NativePlayers {
  const _BusyPlayers(this._folder, this._ends);

  /// A test that waits for itself has to end as well.
  static const _limit = Duration(seconds: 6);

  final String _folder;

  /// Hears when an isolate is gone that was to make a player.
  final SendPort _ends;

  File get _log => File('$_folder/log');
  List<String> get log => _log.existsSync() ? _log.readAsLinesSync() : const [];

  /// Has the next player come to nothing.
  void refuse() => File('$_folder/refuse').createSync();

  /// Has the next call for a player fail before it gets to the TV.
  void fail() => File('$_folder/fail').createSync();
  void hold(String call) => File('$_folder/$call').createSync();
  void letGo(String call) => File('$_folder/$call').deleteSync();

  T _take<T>(String call, T answer) {
    _log.writeAsStringSync('$call\n', mode: FileMode.append, flush: true);
    final watch = Stopwatch()..start();
    while (File('$_folder/$call').existsSync() && watch.elapsed < _limit) {
      sleep(const Duration(milliseconds: 5));
    }
    _log.writeAsStringSync('$call is over\n', mode: FileMode.append, flush: true);
    return answer;
  }

  /// Where the players tell what happens to them.
  static late SendPort events;

  @override
  void listen(RawReceivePort port) => events = port.sendPort;

  /// A player is called by the number at the end of its address. Without one it fails wherever it is made.
  @override
  int create(CreateMessage message) {
    Isolate.current.addOnExitListener(_ends);
    final id = int.parse(message.uri!.split('/').last);
    final failure = File('$_folder/fail');
    if (failure.existsSync()) {
      failure.deleteSync();
      throw const FormatException('no');
    }

    final refusal = File('$_folder/refuse');
    if (refusal.existsSync()) {
      refusal.deleteSync();
      return _take('create $id', -1);
    }

    return _take('create $id', id);
  }

  @override
  String? describe(int id) =>
      _take('describe $id', '{"event":"initialized","duration":[0,5000],"width":1920,"height":1080}');

  @override
  int pause(int id) => _take('pause $id', 0);

  @override
  int play(int id) => _take('play $id', 0);

  @override
  int dispose(int id) => _take('dispose $id', 0);

  @override
  int retire(int id) => 0;

  @override
  int release(int id) => 0;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The first isolate takes a while to begin, which says nothing about players.
  setUpAll(() => PlayerLine().close());

  late _BusyPlayers players;
  late ReceivePort ends;
  late VideoPlayerTizen sut;
  late Timer beat;
  late Stopwatch sinceBeat;
  late Duration standstill;

  void noteStandstill() =>
      standstill = Duration(microseconds: max(standstill.inMicroseconds, sinceBeat.elapsedMicroseconds));

  setUp(() {
    final folder = Directory.systemTemp.createTempSync('busy_players');
    ends = ReceivePort();
    players = _BusyPlayers(folder.path, ends.sendPort);
    sut = VideoPlayerTizen(native: players);
    standstill = Duration.zero;
    sinceBeat = Stopwatch()..start();
    beat = Timer.periodic(const Duration(milliseconds: 10), (_) {
      noteStandstill();
      sinceBeat.reset();
    });
    addTearDown(() {
      beat.cancel();
      ends.close();
      folder.deleteSync(recursive: true);
    });
  });

  Future<int?> create(Object id) =>
      sut.create(DataSource(sourceType: DataSourceType.network, uri: 'http://server/$id'));

  Future<void> until(String line) async {
    while (!players.log.contains(line)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  /// Twice as long as a busy PC may take to come back to the test.
  const aWhile = Duration(seconds: 2);

  test('the app goes on while a player is being made', () async {
    players.hold('create 1');
    Timer(aWhile, () => players.letGo('create 1'));

    expect(await create(1), 1);

    noteStandstill();
    expect(standstill, lessThan(aWhile ~/ 2));
  });

  test('the app goes on while a player closes, and nobody makes another one beside it', () async {
    await create(1);
    players.hold('dispose 1');
    final closing = sut.dispose(1);
    final next = create(2);
    await until('dispose 1');

    // Longer than anybody ever waited for it.
    await Future<void>.delayed(const Duration(milliseconds: 3500));
    expect(players.log, isNot(contains('create 2')));

    players.letGo('dispose 1');
    await closing;
    expect(await next, 2);
    expect(players.log, [
      'create 1',
      'create 1 is over',
      'dispose 1',
      'dispose 1 is over',
      'create 2',
      'create 2 is over',
    ]);
    noteStandstill();
    expect(standstill, lessThan(aWhile ~/ 2));
  });

  test('a TV that wants the drawing thread to make its players gets that', () async {
    players.refuse();
    expect(await create(1), 1);
    expect(await create(2), 2);

    expect(players.log.where((line) => line.endsWith('over')), hasLength(3));
  });

  test('a TV that cannot be asked from anywhere else is asked by the drawing thread', () async {
    players.fail();
    expect(await create(1), 1);
    expect(await create(2), 2);

    expect(players.log.where((line) => line.endsWith('over')), hasLength(2));
  });

  for (final (what, id) in [('is refused', -1), ('fails', 'none')]) {
    test('a player that $what everywhere leaves no isolate behind', () async {
      await expectLater(create(id), throwsA(isA<PlatformException>()));

      await ends.first.timeout(aWhile);
    });
  }

  test('a player that nobody can make is said to be missing, and the next one is tried again beside the app', () async {
    players.refuse();
    final nobody = create(-1);
    await expectLater(nobody, throwsA(isA<PlatformException>()));

    players.hold('create 1');
    Timer(aWhile, () => players.letGo('create 1'));
    expect(await create(1), 1);

    noteStandstill();
    expect(standstill, lessThan(aWhile ~/ 2));
  });

  test('a player that was told to close goes on with what it was told before', () async {
    await create(1);
    players.hold('play 1');
    final playing = sut.play(1);
    await until('play 1');
    final closing = sut.dispose(1);

    players.letGo('play 1');
    await (playing, closing).wait;

    expect(players.log.skip(2), ['play 1', 'play 1 is over', 'dispose 1', 'dispose 1 is over']);
  });

  test('a player that is ready is asked about its video beside the app', () async {
    await create(1);
    final events = sut.videoEventsFor(1);
    players.hold('describe 1');
    Timer(aWhile, () => players.letGo('describe 1'));
    _BusyPlayers.events.send([1, '{"event":"prepared"}']);

    final event = await events.first;

    expect(
      (event.eventType, event.size, event.duration!.end),
      (VideoEventType.initialized, const Size(1920, 1080), const Duration(seconds: 5)),
    );
    noteStandstill();
    expect(standstill, lessThan(aWhile ~/ 2));
  });

  test('a player that closes meanwhile says nothing more', () async {
    await create(1);
    final heard = sut.videoEventsFor(1).toList();
    _BusyPlayers.events.send([1, '{"event":"prepared"}']);
    await sut.dispose(1);

    expect(await heard, isEmpty);
  });

  test('a player at the end of its video is paused, so that it can play again', () async {
    await create(1);
    final events = sut.videoEventsFor(1);
    _BusyPlayers.events.send([1, '{"event":"completed"}']);

    expect((await events.first).eventType, VideoEventType.completed);
    await until('pause 1 is over');
  });
}

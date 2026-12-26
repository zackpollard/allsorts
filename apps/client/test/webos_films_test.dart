@TestOn('linux')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:math';

import 'package:client/platform/shared/c_library.dart';
import 'package:client/platform/webos/player_library.dart';
import 'package:client/platform/webos/player_window.dart';
import 'package:client/platform/webos/webos_player.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'stand_ins/webos_stand_in.dart';

/// The way to an LG TV's library for films as it is in the app, with a library behind it that stands in for the TV's. How a
/// real one behaves has to be seen on a TV.
void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  /// Shorter than any call here takes, and longer than a busy computer keeps the app waiting.
  const instant = Duration(milliseconds: 400);

  late Directory folder;
  late DynamicLibrary native;
  late void Function(String rules) rule;
  late List<String> Function() readCalls;

  /// What the app does as it ends.
  late void Function() end;
  late HttpServer server;

  /// The pieces of a channel or a recording, of a second each.
  late int pieces;
  late bool isWhole;

  /// Until then the server says nothing about the film.
  Completer<void>? answer;

  late WebosPlayer sut;
  late Timer beat;
  late Stopwatch sinceBeat;
  late Duration standstill;

  setUpAll(() async {
    folder = Directory.systemTemp.createTempSync('films');
    final (:tv, :app) = await openFilms(folder, standIn: 'ndl_media.cc');
    native = app;
    final tell = tv.lookupFunction<Void Function(Pointer<Uint8>), void Function(Pointer<Uint8>)>('stand_in_rule');
    final say = tv.lookupFunction<Pointer<Uint8> Function(), Pointer<Uint8> Function()>('stand_in_said');
    rule = (rules) => withText(rules, tell);
    readCalls = () => const LineSplitter().convert(readText(say()));
    end = native.lookupFunction<Void Function(), void Function()>('_Z8EndFilmsv');
  });
  tearDownAll(() => folder.deleteSync(recursive: true));

  void noteStandstill() =>
      standstill = Duration(microseconds: max(standstill.inMicroseconds, sinceBeat.elapsedMicroseconds));

  setUp(() async {
    rule('');
    readCalls();
    (pieces, isWhole, answer) = (4, false, null);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      await answer?.future;
      final path = request.uri.path;
      if (path.contains('missing')) {
        request.response.statusCode = HttpStatus.notFound;
      } else if (path.endsWith('.m3u8')) {
        request.response.writeAll([
          '#EXTM3U\n',
          for (var piece = 0; piece < pieces; piece++) '#EXTINF:1.0,\n$piece.ts\n',
          if (isWhole) '#EXT-X-ENDLIST\n',
        ]);
      } else {
        request.response.write('film');
      }
      await request.response.close();
    });
    giveWindows(messenger);
    final logger = MemoryLogger();
    sut = WebosPlayer(
      films: FilmLibrary(NativeFilms(native), logger: logger),
      window: FilmWindow(logger: logger),
      appId: 'org.everyfin',
      readTable: (_) async => '',
    );
    standstill = Duration.zero;
    sinceBeat = Stopwatch()..start();
    beat = Timer.periodic(const Duration(milliseconds: 5), (_) {
      noteStandstill();
      sinceBeat.reset();
    });
  });
  tearDown(() async {
    beat.cancel();
    if (answer case final waiting? when !waiting.isCompleted) {
      waiting.complete();
    }
    await server.close(force: true);
  });

  Future<PlayerSession> open(String name, {bool isGrowing = false, Duration? start}) async {
    final session = await sut.open(
      Uri.http('127.0.0.1:${server.port}', name),
      isGrowing: isGrowing,
      picture: (aspectRatio: null, frameRate: null, mayScreenFollow: false),
    );
    addTearDown(session.close);
    await session.prepare(start: start);
    return session;
  }

  Future<void> wait(int milliseconds) => Future<void>.delayed(Duration(milliseconds: milliseconds));

  /// The calls so far, without what they were about. The TV was never asked two things at once.
  List<String> findCalls() {
    final lines = readCalls();
    expect(lines.last, isIn(const ['at once 0', 'at once 1']));
    return [
      for (final line in lines)
        if (!line.contains('begin') && line != lines.last) line.split(' ')[1],
    ];
  }

  test('plays a film to its end, with jumps, pauses and another speed', () async {
    rule('duration=60000 width=720 height=576 sounds=3');
    final session = await open('film.mkv', start: const Duration(seconds: 20));
    final events = <PlayerEvent>[];
    session.events.listen(events.add);
    expect(sut.pictureSize.value, const Size(720, 576));

    await session.play();
    await wait(300);
    expect((await session.getPosition()).inMilliseconds, inInclusiveRange(20200, 21500));
    expect(await session.selectAudio((count) => count - 1), isTrue);

    await session.pause();
    final place = await session.getPosition();
    await wait(100);
    expect(await session.getPosition(), place);

    await session.seek(const Duration(seconds: 58));
    expect(await session.setSpeed(2), isTrue);
    await session.play();
    await wait(1800);
    expect(events, [isA<PlayerEnded>()]);

    await session.close();
    expect(findCalls(), ['load', 'play', 'sound', 'pause', 'seek', 'play', 'speed', 'unload']);
  });

  test('is where it was sent, also while the TV has yet to fetch what is there', () async {
    rule('duration=600000 buffering=600');
    const start = Duration(minutes: 2);
    final session = await open('film.mkv', start: start);
    await session.seek(start);
    expect(findCalls(), ['load']);
    await session.play();
    await wait(500);

    for (final place in const [Duration(minutes: 9), Duration(minutes: 1), Duration(minutes: 9, seconds: 50)]) {
      await session.seek(place);
      expect(await session.getPosition(), place);
      await wait(300);
      expect(await session.getPosition(), place);
    }
    await wait(1200);
    expect((await session.getPosition()).inMilliseconds, inInclusiveRange(590100, 592000));
  });

  test('says what the server and the TV do not have', () async {
    await expectLater(open('missing.mkv'), throwsA(isA<PlayerException>()));

    rule('load.error=201');
    await expectLater(
      open('film.mkv'),
      throwsA(isA<PlayerException>().having((error) => error.isRefusal, 'isRefusal', isTrue)),
    );

    rule('load.result=-1');
    await expectLater(open('film.mkv'), throwsA(isA<FilmRefusal>()));
  });

  test('never has the app wait, however long the TV takes over each call', () async {
    const calls = ['load', 'play', 'pause', 'seek', 'speed', 'sound', 'position', 'unload'];
    rule(calls.map((call) => '$call.takes=600').join(' '));

    final session = await open('film.mkv');
    await [
      session.play(),
      session.seek(const Duration(minutes: 1)),
      session.selectAudio((_) => 0),
      session.setSpeed(1.5),
      session.getPosition(),
      session.pause(),
    ].wait;
    await session.close();

    noteStandstill();
    expect(standstill, lessThan(instant));
    expect(findCalls().last, 'unload');
  });

  test('closes while the film waits for this very program, which goes on answering', () async {
    rule('unload.waits=1');
    final waiting = answer = Completer();
    final session = await sut.open(Uri.http('127.0.0.1:${server.port}', 'film.mkv'));
    final failing = expectLater(session.prepare(), throwsA(isA<PlayerException>()));
    await wait(200);

    var isClosed = false;
    final closing = session.close().then((_) => isClosed = true);
    await failing;
    await wait(800);
    expect(isClosed, isFalse);
    expect(standstill, lessThan(instant));

    waiting.complete();
    await closing.timeout(const Duration(seconds: 2));
  });

  test('opens the next film while the last one takes long to go', () async {
    final last = await open('film.mkv');
    rule('unload.after=1500');
    final watch = Stopwatch()..start();
    final closing = last.close().then((_) => watch.elapsed);

    final next = await open('film.mkv');
    await next.play();
    expect(watch.elapsed, lessThan(const Duration(milliseconds: 1000)));
    expect(await closing, greaterThanOrEqualTo(const Duration(milliseconds: 1500)));
    expect(await next.getPosition(), greaterThan(const Duration(milliseconds: 500)));
    expect(sut.pictureSize.value, isNotNull);
  });

  test('takes everything that is said twice once', () async {
    rule('duration=1000 load.twice=1 play.twice=1 seek.twice=1 end.twice=1 unload.twice=1');
    final session = await open('film.mkv');
    final events = <PlayerEvent>[];
    session.events.listen(events.add);
    await session.seek(const Duration(milliseconds: 300));
    await session.seek(const Duration(milliseconds: 600));
    await session.play();
    await wait(1500);
    expect(events, [isA<PlayerEnded>()]);

    await session.close();
    final next = await open('film.mkv');
    await next.close();
    expect(findCalls(), ['load', 'seek', 'seek', 'play', 'unload', 'load', 'unload']);
  });

  test('changes the channel as often as somebody presses, and leaves none behind', () async {
    for (var channel = 0; channel < 12; channel++) {
      final session = await sut.open(
        Uri.http('127.0.0.1:${server.port}', '$channel.m3u8'),
        isGrowing: true,
        picture: (aspectRatio: null, frameRate: null, mayScreenFollow: false),
      );
      final opening = session.prepare().then((_) => session.play()).then((_) {}, onError: (_) {});
      await wait(channel * 15);
      await session.close();
      await opening;
    }

    final calls = readCalls();
    int count(RegExp call) => calls.where(call.hasMatch).length;
    expect(calls.last, 'at once 1');
    expect(count(RegExp(' load ')), greaterThan(1));
    expect(count(RegExp(r' unload$')), count(RegExp(' load ')));
    expect(standstill, lessThan(instant));
  });

  test('goes on with a recording as it grows, and ends with it', () async {
    pieces = 2;
    final session = await open('recording.m3u8', isGrowing: true);
    final events = <PlayerEvent>[];
    session.events.listen(events.add);
    await session.play();
    await wait(700);
    expect((await session.getArrival()).buffered, isNotNull);

    (pieces, isWhole) = (3, true);
    await wait(4500);
    expect(events, [isA<PlayerEnded>()]);
    expect((await session.getPosition()).inSeconds, 3);
  });

  test('jumps to what the server has yet to make', () async {
    (pieces, isWhole) = (600, true);
    final session = await open('film.m3u8');
    await session.play();
    await session.seek(const Duration(seconds: 500));
    await wait(300);
    expect((await session.getPosition()).inSeconds, inInclusiveRange(500, 502));
  });

  test('has the TV end every film before the window goes, and hears nothing afterwards', () async {
    final session = await open('film.mkv');
    final events = <PlayerEvent>[];
    session.events.listen(events.add);
    await session.play();
    rule('unload.after=200');

    final watch = Stopwatch()..start();
    end();
    expect(watch.elapsed.inMilliseconds, inInclusiveRange(200, 1500));
    expect(findCalls().last, 'unload');
    await wait(100);
    expect(events, isEmpty);
  });

  test('waits with the window for a film that was going already, and does not end it twice', () async {
    final session = await open('film.mkv');
    rule('unload.after=600');
    unawaited(session.close());
    await wait(100);

    final watch = Stopwatch()..start();
    end();
    expect(watch.elapsed.inMilliseconds, inInclusiveRange(300, 1500));
    expect(findCalls(), ['load', 'unload']);
  });

  test('has the TV end what it did not let go before, and leaves the window as long as it may be there', () async {
    final session = await open('film.mkv');
    rule('unload.result=-1');
    unawaited(session.close());
    await wait(100);
    expect(findCalls(), ['load', 'unload']);

    final watch = Stopwatch()..start();
    end();
    expect(watch.elapsed.inMilliseconds, greaterThan(2500));
    expect(findCalls(), ['unload']);

    rule('');
    end();
    expect(findCalls(), ['unload']);
  });

  test('asks the TV nothing about a place without a film', () async {
    rule('load.result=-1');
    final session = await sut.open(Uri.http('127.0.0.1:${server.port}', 'film.mkv'));
    await expectLater(session.prepare(), throwsA(isA<FilmRefusal>()));

    final watch = Stopwatch()..start();
    await session.close();
    end();
    expect(watch.elapsed, lessThan(instant));
    expect(findCalls(), ['load']);
  });
}

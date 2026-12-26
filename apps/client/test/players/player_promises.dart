import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart' show VideoRangeType;

import 'video_server.dart';

/// What the app counts on from every [VideoPlayer], tried on a real one. The [videos] are those of
/// `tool/make_test_videos.sh`, in files of the [kind] that it was told to make.
///
/// Some players leave something to the device: whether it says what the screen shows of an ordinary film ([knowsSdr]) and
/// of one in HDR ([knowsHdr]), and whether it counts what comes from the device itself ([countsOwn]). Not all of them hand
/// out the subtitles in a file ([handsOutSubtitles]).
void describePlayer(
  Future<VideoPlayer> Function() create, {
  required Directory videos,
  String kind = 'mkv',
  bool knowsSdr = true,
  bool knowsHdr = true,
  bool countsOwn = true,
  bool handsOutSubtitles = false,
}) {
  /// How far apart two pictures are, and what is lost by asking.
  const near = Duration(milliseconds: 60);

  /// Longer than anything here takes, also on a busy computer.
  const limit = Duration(seconds: 10);

  /// Nobody notices this.
  const instant = Duration(milliseconds: 300);

  late VideoPlayer sut;
  late VideoServer server;
  setUpAll(() async => sut = await create());
  setUp(() async => server = await VideoServer.start(videos));
  tearDown(() => server.close());

  Future<PlayerSession> open(
    String name, {
    Duration? start,
    bool isGrowing = false,
    ExpectedPicture? picture = (aspectRatio: null, frameRate: null, mayScreenFollow: false),
  }) async {
    final session = await sut.open(server.find(name), isGrowing: isGrowing, picture: picture);
    addTearDown(session.close);
    await session.prepare(start: start);
    return session;
  }

  /// How far it gets in a [span] of real time.
  Future<Duration> measure(PlayerSession session, {Duration span = const Duration(seconds: 1)}) async {
    final (before, watch) = (await session.getPosition(), Stopwatch()..start());
    await Future<void>.delayed(span);
    final after = await session.getPosition();
    return (after - before) * (span.inMicroseconds / watch.elapsedMicroseconds);
  }

  Future<void> waitUntil(FutureOr<bool> Function() isSo) async {
    final watch = Stopwatch()..start();
    while (!await isSo()) {
      expect(watch.elapsed, lessThan(limit), reason: 'It never came to that');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  Matcher isNear(Duration place, {Duration by = near}) =>
      predicate<Duration>((position) => (position - place).abs() <= by, 'within ${by.inMilliseconds} ms of $place');
  Matcher fails({required bool isRefusal}) =>
      throwsA(isA<PlayerException>().having((error) => error.isRefusal, 'isRefusal', isRefusal));

  group('A player that opens', () {
    const place = Duration(milliseconds: 7320);

    test('begins where it was told to, and has nothing left to jump', () async {
      final session = await open('film.$kind', start: place);
      expect(await session.getPosition(), isNear(place));

      await session.seek(place).timeout(instant);
      await session.play();
      expect(await session.getPosition(), isNear(place, by: const Duration(seconds: 1)));
    });

    test('goes elsewhere after all', () async {
      final session = await open('film.$kind', start: place);

      await session.seek(Duration.zero);

      expect(await session.getPosition(), isNear(Duration.zero));
    });

    test('says that it is over when told to begin past the end', () async {
      final session = await open('short.$kind', start: const Duration(minutes: 1));
      final ending = session.events.first;
      await session.play();

      expect(await ending.timeout(limit), isA<PlayerEnded>());
    });

    test('fails where there is no video, which may be better next time', () async {
      await expectLater(open('missing.$kind'), fails(isRefusal: false));
    });

    test('takes nothing from a server that nobody vouches for, as someone may stand between', () async {
      final untrusted = await VideoServer.startUntrusted(videos);
      addTearDown(untrusted.close);
      final session = await sut.open(untrusted.find('film.$kind'));
      addTearDown(session.close);

      await expectLater(session.prepare(), fails(isRefusal: false));
    });

    test('refuses what is no video', () => expectLater(open('noise.$kind'), fails(isRefusal: true)));

    test('refuses a film whose picture it cannot decode, rather than play the sound of it', () async {
      await expectLater(open('unknown.$kind'), fails(isRefusal: true));
    });

    test('closes at once while the server does not answer, and the next one plays', () async {
      final stuck = await sut.open(server.find(VideoServer.silent));
      final failing = expectLater(stuck.prepare(), throwsA(isA<PlayerException>()));
      await Future<void>.delayed(const Duration(milliseconds: 200));

      await stuck.close().timeout(instant);
      await failing.timeout(instant);
      final next = await open('film.$kind').timeout(limit);
      await next.play();

      expect(await measure(next), isNear(const Duration(seconds: 1), by: const Duration(milliseconds: 300)));
    });

    test('takes the next video while it closes the last', () async {
      final last = await open('film.$kind');
      await last.play();
      unawaited(last.close());

      final next = await open('short.$kind');
      final ending = next.events.first;
      await next.play();

      expect(await ending.timeout(limit), isA<PlayerEnded>());
    });
  });

  group('A player that plays', () {
    test('goes as fast as it is told', () async {
      final session = await open('film.$kind');
      await session.play();
      await waitUntil(() async => await session.getPosition() > const Duration(milliseconds: 200));

      expect(await session.setSpeed(2), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 500));

      expect(await measure(session), isNear(const Duration(seconds: 2), by: const Duration(milliseconds: 400)));
    });

    test('begins each video at normal speed', () async {
      final last = await open('film.$kind');
      await last.setSpeed(2);
      await last.close();

      final next = await open('film.$kind');
      await next.play();
      await Future<void>.delayed(const Duration(milliseconds: 500));

      expect(await measure(next), isNear(const Duration(seconds: 1), by: const Duration(milliseconds: 300)));
    });

    test('stands still while it is paused', () async {
      final session = await open('film.$kind');
      await session.play();
      await waitUntil(() async => await session.getPosition() > const Duration(milliseconds: 200));

      await session.pause();
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(await measure(session), Duration.zero);
    });

    test('jumps to the very place, back and ahead', () async {
      final session = await open('film.$kind');
      for (final place in const [Duration(milliseconds: 9480), Duration(milliseconds: 3200), Duration(seconds: 16)]) {
        await session.seek(place).timeout(limit);
        expect(await session.getPosition(), isNear(place));
      }
    });

    test('ends up at the last of several jumps', () async {
      final session = await open('film.$kind');
      await session.play();
      const last = Duration(seconds: 12);

      await [const Duration(seconds: 15), const Duration(seconds: 3), last].map(session.seek).wait.timeout(limit);

      expect(await session.getPosition(), isNear(last, by: const Duration(milliseconds: 500)));
    });

    test('chooses its sound by the order in the file', () async {
      final session = await open('film.$kind');
      int? count;

      expect(await session.selectAudio((found) => (count = found) - 1), isTrue);
      expect(count, 2);
      expect(await session.selectAudio((_) => null), isFalse);
    });

    test('says once that it is over', () async {
      final session = await open('short.$kind');
      final events = <PlayerEvent>[];
      session.events.listen(events.add);
      await session.play();

      await waitUntil(() => events.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(events, [isA<PlayerEnded>()]);
    });

    test('says that it is over after a jump past the end', () async {
      final session = await open('film.$kind');
      final ending = session.events.first;
      await session.play();

      await session.seek(const Duration(minutes: 1)).timeout(limit);

      expect(await ending.timeout(limit), isA<PlayerEnded>());
    });

    test('does not take a connection that broke off for the end', () async {
      final session = await open('${VideoServer.cut}.$kind', start: const Duration(seconds: 8));
      await session.setSpeed(2);
      final ending = session.events.first;
      await session.play();

      expect(await ending.timeout(const Duration(seconds: 20)), isA<PlayerFailed>());
    });

    test('goes on to the end when the connection comes back', () async {
      final session = await open('${VideoServer.interrupted}.$kind', start: const Duration(seconds: 8));
      await session.setSpeed(2);
      final ending = session.events.first;
      await session.play();

      expect(await ending.timeout(const Duration(seconds: 20)), isA<PlayerEnded>());
    });

    test('plays a song', () async {
      final session = await open('song.flac', picture: null);
      final ending = session.events.first;
      await session.setVolume(0.5);
      await session.play();

      expect(await ending.timeout(limit), isA<PlayerEnded>());
    });

    test('tells what came in, and what waits to be shown', () async {
      final session = await open('film.$kind');
      await session.play();

      await waitUntil(() async {
        final arrival = await session.getArrival();
        return (!countsOwn || (arrival.received ?? 0) > 0) &&
            (arrival.buffered ?? Duration.zero) > const Duration(seconds: 2);
      });
    });

    if (countsOwn) {
      test('counts nothing while nothing comes in', () async {
        final session = await open('${VideoServer.stalled}.$kind');
        await session.play();
        Future<int> count() async => (await session.getArrival()).received ?? 0;
        await waitUntil(() async => await count() > 0);

        // Some of it is still on its way, and players look at this about once a second.
        await Future<void>.delayed(const Duration(seconds: 5));
        final before = await count();
        await Future<void>.delayed(const Duration(seconds: 2));

        expect(await count() - before, 0);
      });
    }

    for (final (file, isHdr) in [if (knowsSdr) ('film.$kind', false), if (knowsHdr) ('hdr.$kind', true)]) {
      test('says what the screen shows of ${isHdr ? 'a film in HDR' : 'an ordinary film'}', () async {
        final session = await open(file);
        await session.play();

        ShownRange? shown;
        await waitUntil(() async => (shown = await session.getShownRange()) != null);

        expect(shown!.range != VideoRangeType.sdr || shown!.isConverted, isHdr);
      });
    }

    test('never fails where someone only wants to know how it goes, also once it is closed', () async {
      final session = await open('film.$kind');
      List<Future<Object?>> ask() => [session.getShownRange(), session.getPictureWork(), session.getArrival()];

      final before = ask();
      await session.close();

      await expectLater([...before, ...ask()].wait, completes);
    });

    test('refuses everything once it is closed', () async {
      final session = await open('film.$kind');
      await session.close();

      await expectLater(session.play(), throwsA(isA<PlayerException>()));
      await expectLater(session.getPosition(), throwsA(isA<PlayerException>()));
    });
  });

  if (handsOutSubtitles) {
    group('A player that hands out subtitles', () {
      const english = 0;
      const danish = 1;
      const inFirst = Duration(seconds: 3);
      const inSecond = Duration(seconds: 10);

      /// What is read of those at a [place] from now on.
      InnerWords listen(PlayerSession session, int place, {List<InnerPiece>? into}) {
        final words = InnerWords(isStyled: place == danish);
        final listening = session.readSubtitles(place).listen((pieces) {
          words.addAll(pieces);
          into?.addAll(pieces);
        });
        addTearDown(listening.cancel);
        return words;
      }

      test('says which are in the file', () async {
        final session = await open('subtitles.mkv');

        // Each player has its own way to write a language.
        final listed = await session.listSubtitles();
        expect(
          [for (final (:kind, :language) in listed) (kind, shortLanguage(language))],
          [(SubtitleKind.text, 'en'), (SubtitleKind.styled, 'da')],
        );
      });

      test('has the line of this moment while it stands still, and that of another place after a jump', () async {
        final session = await open('subtitles.mkv', start: inFirst);
        final words = listen(session, english);
        await waitUntil(() => words.at(inFirst).main.isNotEmpty);
        expect(words.at(inFirst).main.runs, [
          (text: 'Good ', style: (isItalic: false, isBold: false, color: null)),
          (text: 'morning', style: (isItalic: true, isBold: false, color: null)),
        ]);
        // Some versions of mpv end a line a little early.
        expect(words.changeAfter(inFirst)!.inMilliseconds, closeTo(6000, 50));

        await session.seek(inSecond);

        await waitUntil(() => words.at(inSecond).main.isNotEmpty);
        expect(words.at(inSecond).main.runs, [
          (text: 'Good & ', style: (isItalic: false, isBold: false, color: 0xff8000)),
          (text: 'bright', style: (isItalic: false, isBold: true, color: 0xff8000)),
          (text: ' evening', style: (isItalic: false, isBold: false, color: null)),
        ]);
      });

      test('has two at once, and says how styled ones look before their first line', () async {
        final session = await open('subtitles.mkv');
        final pieces = <InnerPiece>[];
        final styled = listen(session, danish, into: pieces);
        final words = listen(session, english);
        await session.play();

        await waitUntil(() => styled.at(inFirst).main.isNotEmpty && words.at(inFirst).main.isNotEmpty);

        expect(styled.at(inFirst).main.text, 'Bakery, open\nCome in');
        final file = StyledFile.read(utf8.encode((pieces.first as InnerHeader).text))..add(pieces);
        expect(file.events.map((event) => (event.style, event.layer, event.text)), [
          ('Sign', 3, 'Bakery, open'),
          ('Sign', 3, r'{\i1}Come in'),
        ]);
        expect(file.findStyle('Sign')?.family, 'Arial');
      });

      test('goes on as it did when they are turned on and off, and with the next video none are on', () async {
        final session = await open('subtitles.mkv');
        await session.play();
        final pieces = <InnerPiece>[];
        final listening = session.readSubtitles(danish).listen(pieces.addAll);
        await waitUntil(() => pieces.isNotEmpty);
        await listening.cancel();
        final read = pieces.length;
        expect(await measure(session), isNear(const Duration(seconds: 1), by: const Duration(milliseconds: 300)));

        await open('subtitles.mkv', start: inFirst);
        await Future<void>.delayed(instant);

        expect(pieces, hasLength(read));
      });
    });
  }

  group('A video that is still being made', () {
    test('starts at its beginning, goes on as it grows, and ends when all of it is there', () async {
      final session = await open('live.m3u8', isGrowing: true);
      final ending = session.events.first;
      await session.play();
      await session.seek(Duration.zero).timeout(limit);
      expect(await session.getPosition(), isNear(Duration.zero, by: const Duration(milliseconds: 500)));

      final making = Timer.periodic(const Duration(milliseconds: 900), (_) => server.pieces++);
      addTearDown(making.cancel);
      await waitUntil(() async => await session.getPosition() > const Duration(seconds: 4));
      await session.seek(const Duration(seconds: 1)).timeout(limit);
      expect(await session.getPosition(), isNear(const Duration(seconds: 1), by: const Duration(milliseconds: 500)));

      expect(await ending.timeout(const Duration(seconds: 25)), isA<PlayerEnded>());
      expect(server.pieces, greaterThanOrEqualTo(12));
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('is gone to where the server has only just got to, and no jump counts that did not get there', () async {
      final session = await open('live.m3u8', isGrowing: true);
      await session.play();
      await waitUntil(() async => await session.getPosition() > const Duration(milliseconds: 500));
      const place = Duration(seconds: 7);
      server.pieces = 11;

      // Until the player has looked at the list again it knows of nothing there.
      await waitUntil(() => session.seek(place).then((_) => true, onError: (_) => false));

      expect(await session.getPosition(), isNear(place, by: const Duration(milliseconds: 500)));
      await waitUntil(() async => await session.getPosition() > const Duration(milliseconds: 7500));
    });

    test('is never said to have got to where there is nothing of it', () async {
      final session = await open('live.m3u8', isGrowing: true);
      await session.play();
      await waitUntil(() async => await session.getPosition() > const Duration(milliseconds: 500));

      final jump = session.seek(const Duration(hours: 1)).then((_) => true, onError: (_) => false);

      // One player says no, and another waits for it.
      expect(await jump.timeout(const Duration(seconds: 3), onTimeout: () => false), isFalse);
    });
  });
}

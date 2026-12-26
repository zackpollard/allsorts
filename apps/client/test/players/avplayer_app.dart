import 'dart:async';
import 'dart:io';

import 'package:client/platform/shared/apple_player.dart';
import 'package:client/platform/shared/video_hole.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../harness.dart';
import 'device_videos.dart';
import 'player_promises.dart';
import 'video_server.dart';

/// Tries Apple's player on a simulated device, as an app of its own that `tool/test_ios_player.sh` puts there, and prints
/// how it goes.
void main() {
  runZoned(
    () => unawaited(_try()),
    zoneSpecification: ZoneSpecification(
      // What is printed goes to the log of the device otherwise.
      print: (_, _, _, line) {
        stdout.writeln(line);
        if (line.endsWith('All tests passed!') || line.endsWith('Some tests failed.')) {
          exit(0);
        }
      },
    ),
  );
}

Future<void> _try() async {
  WidgetsFlutterBinding.ensureInitialized();
  final sut = ApplePlayer(MemoryLogger());
  runApp(VideoHole(picture: sut.pictureSize, shape: sut.shape, onFrame: sut.moveTo));
  final videos = await fetchVideos();

  describePlayer(() async => sut, videos: videos, kind: 'mp4');

  group('AVPlayer', () {
    late VideoServer server;
    setUp(() async => server = await VideoServer.start(videos));
    tearDown(() => server.close());

    Future<PlayerSession> open(
      String name, {
      bool isGrowing = false,
      bool hasPicture = true,
      bool hasSound = false,
      Duration? start,
    }) async {
      final session = await sut.open(
        server.find(name),
        isGrowing: isGrowing,
        picture: hasPicture ? (aspectRatio: null, frameRate: null, mayScreenFollow: false) : null,
        hasSound: hasSound,
      );
      addTearDown(session.close);
      await session.prepare(start: start);
      return session;
    }

    Matcher isRefused() => throwsA(isA<PlayerException>().having((error) => error.isRefusal, 'isRefusal', isTrue));

    for (final name in ['unheard.mp4', 'undeclared.mp4']) {
      test('refuses a film like $name whose sound it cannot decode, rather than play it silently', () async {
        await expectLater(open(name, hasSound: true), isRefused());
      });
    }

    for (final (where, start) in [
      ('at its beginning', Duration.zero),
      ('close to its end', const Duration(seconds: 50)),
    ]) {
      test('refuses a film that it says it can decode, when no picture comes of it $where', () async {
        await expectLater(open('dark.mp4', start: start), isRefused());
      });
    }

    for (final (where, start, pace) in [
      // The last whole picture is 9 seconds before this one, and all of them in between have to come first.
      ('in the middle', const Duration(seconds: 69), 112 * 1000),
      // It is 18 seconds before this one, and what little follows comes sooner than those.
      ('close to its end', const Duration(milliseconds: 198500), 160 * 1000),
    ]) {
      test('waits for a picture that takes long over a slow line $where, rather than refuse the film', () async {
        server.pace = pace;

        await expectLater(open('long.mp4', start: start), completes);
      });
    }

    test('bears with a picture that comes late after a jump, while the sound goes on already', () async {
      // Enough for the sound never to stop, which would hide the fault.
      server.pace = 250 * 1000;
      final session = await open('long.mp4');
      final events = <PlayerEvent>[];
      session.events.listen(events.add);
      await session.play();
      await Future<void>.delayed(const Duration(milliseconds: 1500));

      // The last whole picture is 19 seconds before this one. The jump is over long before all of them have come.
      await session.seek(const Duration(seconds: 119));
      await Future<void>.delayed(const Duration(seconds: 10));

      expect(events, isEmpty);
    });

    test('shows a film before it has gathered much of it, and goes elsewhere in it as soon while it rests', () async {
      // Left alone, a real device would take longer than this: it first gathers a minute of the film.
      server.pace = 800 * 1000;
      final session = await open('long.mp4', start: const Duration(seconds: 69)).timeout(const Duration(seconds: 6));
      // A simulated one gathers nearly 7 seconds.
      expect((await session.getArrival()).buffered, lessThan(const Duration(milliseconds: 5500)));

      // Over a quick line it would be there soon enough either way. Left alone, it takes 7 seconds over this one.
      server.pace = 200 * 1000;
      await session.seek(const Duration(seconds: 128)).timeout(const Duration(seconds: 4));
    });

    for (final (what, name) in [('a file', 'long.mp4'), ('the pieces of a list', 'live.m3u8')]) {
      test('tells for how long $what came in, which says how quick the line is', () async {
        server.pace = 100 * 1000;
        final session = await open(name);
        await session.play();
        // All that there is of the list has come by then, and the time does not go on.
        await Future<void>.delayed(const Duration(seconds: 8));

        final arrival = await session.getArrival();
        expect(arrival.received! / arrival.busy!.inMilliseconds * 1000, inInclusiveRange(50 * 1000, 120 * 1000));
      });
    }

    test('can be told anything while it still gets a picture ready', () async {
      server.pace = 400 * 1000;
      final session = await open('long.mp4', start: const Duration(seconds: 61));

      final jumps = [
        for (final place in const [20, 128, 50]) session.seek(Duration(seconds: place)),
      ];
      await session.play();
      jumps.add(session.seek(const Duration(seconds: 100)));
      await session.pause();
      await jumps.wait.timeout(const Duration(seconds: 15));
      expect((await session.getPosition()).inSeconds, 100);

      final last = expectLater(session.seek(const Duration(seconds: 150)), throwsA(isA<PlayerException>()));
      await session.close();
      await last;
    });

    test('begins where it was told to in what is still being made', () async {
      server.pieces = 8;
      final session = await open('live.m3u8', isGrowing: true, start: const Duration(milliseconds: 2500));

      final place = await session.getPosition();

      expect((place.inMilliseconds - 2500).abs(), lessThan(100));
    });

    test('goes no further than there is of a video that is still being made', () async {
      final session = await open('live.m3u8', isGrowing: true);
      await session.play();

      final jump = session.seek(const Duration(hours: 1)).timeout(const Duration(seconds: 5));

      await expectLater(jump, throwsA(isA<PlayerException>()));
      expect(await session.getPosition(), lessThan(const Duration(seconds: 4)));
    });

    test('waits for a video that has stopped growing, and goes on with it', () async {
      final session = await open('live.m3u8', isGrowing: true);
      final events = <PlayerEvent>[];
      session.events.listen(events.add);
      await session.play();

      await Future<void>.delayed(const Duration(seconds: 12));
      expect(await session.getPosition(), lessThan(const Duration(seconds: 4)));
      server.pieces = 8;
      await Future<void>.delayed(const Duration(seconds: 4));

      expect(await session.getPosition(), greaterThan(const Duration(seconds: 4)));
      expect(events, isEmpty);
    });

    group('that goes over into the next song', () {
      const song = 'song.flac';

      /// Plays a song to its end, where the next one begins by itself.
      Future<void> goOver({void Function()? beforeEnd}) async {
        final session = await open(song, hasPicture: false);
        sut.expect((uri: server.find(song), volume: 1));
        await session.play();
        final end = session.events.first;
        await Future<void>.delayed(const Duration(milliseconds: 1800));
        beforeEnd?.call();
        await end;
        await session.close();
      }

      Future<Duration> openLate() async {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        final session = await open(song, hasPicture: false);
        return session.getPosition();
      }

      test('leaves no gap, however long the app takes to open it', () async {
        await goOver();

        expect((await openLate()).inMilliseconds, inInclusiveRange(400, 800));
      });

      test('keeps what it has of that one when it is only to be louder or quieter', () async {
        await goOver(
          beforeEnd: () {
            server.isEmpty = true;
            sut.expect((uri: server.find(song), volume: 0.5));
          },
        );

        expect((await openLate()).inMilliseconds, inInclusiveRange(400, 800));
      });

      test('stops when that one is taken back, although it has begun', () async {
        await goOver();
        sut.expect(null);

        expect(await openLate(), Duration.zero);
      });

      test('stands still when it is told to pause, and never was to play', () async {
        await goOver();
        final next = await open(song, hasPicture: false);
        await next.pause();
        final place = await next.getPosition();

        await Future<void>.delayed(const Duration(milliseconds: 500));

        expect(await next.getPosition() - place, lessThan(const Duration(milliseconds: 100)));
      });

      test('plays that one anew when it was over before the app opened it', () async {
        await goOver();
        await Future<void>.delayed(const Duration(milliseconds: 3500));

        final next = await open(song, hasPicture: false);
        await next.play();

        await expectLater(next.events.first.timeout(const Duration(seconds: 6)), completion(isA<PlayerEnded>()));
      });
    });

    test('shows a picture as soon as it is ready, and none once it is closed', () async {
      final session = await open('film.mp4');
      expect(sut.pictureSize.value, const Size(320, 180));

      await session.close();
      expect(sut.pictureSize.value, isNull);
    });
  });
}

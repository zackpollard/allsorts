import 'package:client/platform/android/android_player.dart';
import 'package:client/platform/shared/video_hole.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../harness.dart';
import 'device_videos.dart';
import 'player_promises.dart';
import 'video_server.dart';

/// Tries the real player of Android on a device, as an app of its own that `tool/test_android_player.sh` puts there. It says
/// how it goes in the log of the device.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final sut = AndroidPlayer(MemoryLogger());
  runApp(VideoHole(picture: sut.pictureSize, shape: sut.shape, onFrame: sut.moveTo));
  final videos = await fetchVideos();

  describePlayer(() async => sut, videos: videos, handsOutSubtitles: true);

  group('Media3', () {
    late VideoServer server;
    setUp(() async => server = await VideoServer.start(videos));
    tearDown(() => server.close());

    Future<PlayerSession> open(String name, {bool isGrowing = false, bool hasSound = false}) async {
      final session = await sut.open(
        server.find(name),
        isGrowing: isGrowing,
        picture: (aspectRatio: null, frameRate: null, mayScreenFollow: false),
        hasSound: hasSound,
      );
      addTearDown(session.close);
      await session.prepare();
      return session;
    }

    Matcher isRefused() => throwsA(isA<PlayerException>().having((error) => error.isRefusal, 'isRefusal', isTrue));

    test('refuses a film whose sound it cannot decode, rather than play it silently', () async {
      await expectLater(open('unheard.mkv'), isRefused());
    });

    for (final name in ['left-out.avi', 'left-out.mov']) {
      test('refuses a film like $name when it finds no sound where the server has', () async {
        await open(name);

        await expectLater(open(name, hasSound: true), isRefused());
      });
    }

    test('refuses the files of discs, so that the server repackages them', () async {
      await expectLater(open('disc.m2ts'), isRefused());
    });

    test('stops a second before the end of a video that is still being made', () async {
      final session = await open('live.m3u8', isGrowing: true);

      await session.seek(const Duration(milliseconds: 2900)).timeout(const Duration(seconds: 5));

      expect((await session.getPosition()).inMilliseconds, inInclusiveRange(1900, 2100));
    });

    test('says no to a place beyond that, and stays where it is', () async {
      final session = await open('live.m3u8', isGrowing: true);
      await session.play();

      await expectLater(session.seek(const Duration(hours: 1)), throwsA(isA<PlayerException>()));

      expect(await session.getPosition(), lessThan(const Duration(seconds: 2)));
    });

    test('waits for a video that has stopped growing, and goes on with it', () async {
      final session = await open('live.m3u8', isGrowing: true);
      final events = <PlayerEvent>[];
      session.events.listen(events.add);
      await session.play();

      // Media3 by itself gives up on it after three and a half times the length of a piece.
      await Future<void>.delayed(const Duration(seconds: 12));
      expect(await session.getPosition(), lessThan(const Duration(seconds: 4)));
      server.pieces = 8;
      await Future<void>.delayed(const Duration(seconds: 4));

      expect(await session.getPosition(), greaterThan(const Duration(seconds: 4)));
      expect(events, isEmpty);
    });

    test('shows a picture as soon as it is ready, and none once it is closed', () async {
      final session = await open('film.mkv');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(sut.pictureSize.value, const Size(320, 180));

      await session.close();
      expect(sut.pictureSize.value, isNull);
    });
  });
}

import 'dart:io';

import 'package:client/platform/android/android_player.dart';
import 'package:client/platform/shared/video_hole.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../harness.dart';
import 'player_promises.dart';
import 'video_server.dart';

/// Tries the real player of Android on a device, as an app of its own that `tool/test_android_player.sh` puts there. It says
/// how it goes in the log of the device.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final sut = AndroidPlayer(MemoryLogger());
  runApp(VideoHole(picture: sut.pictureSize, shape: sut.shape));
  final videos = await _fetch(Uri.parse(const String.fromEnvironment('TEST_VIDEOS')));

  describePlayer(() async => sut, videos: videos);

  group('Media3', () {
    late VideoServer server;
    setUp(() async => server = await VideoServer.start(videos));
    tearDown(() => server.close());

    Future<PlayerSession> open(String name, {bool isGrowing = false, bool hasSound = false}) async {
      final session = await sut.open(
        server.find(name),
        isGrowing: isGrowing,
        picture: (aspectRatio: null, frameRate: null),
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

    test('goes no further than there is of a video that is still being made', () async {
      final session = await open('live.m3u8', isGrowing: true);
      await session.play();

      await session.seek(const Duration(hours: 1)).timeout(const Duration(seconds: 5));

      expect(await session.getPosition(), lessThan(const Duration(seconds: 4)));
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

/// The videos are made on the PC, which has the encoders for it.
Future<Directory> _fetch(Uri from) async {
  final folder = await Directory.systemTemp.createTemp('videos');
  final http = HttpClient();
  final list = await (await http.getUrl(from.resolve('list.txt'))).close();
  final names = await list.transform(systemEncoding.decoder).join();
  for (final name in names.split('\n').where((name) => name.isNotEmpty)) {
    final video = await (await http.getUrl(from.resolve(name))).close();
    await video.pipe(File('${folder.path}/$name').openWrite());
  }
  return folder;
}

import 'dart:async';

import 'package:client/platform/tizen/tizen_capabilities.dart';
import 'package:client/platform/tizen/tizen_player.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_videohole/video_player_platform_interface.dart' as tizen;

class _FakeTizen extends tizen.VideoPlayerPlatform {
  final log = <String>[];
  final events = StreamController<tizen.VideoEvent>.broadcast(sync: true);
  Completer<void>? holdSeek;
  bool canSetSpeed = true;

  @override
  Stream<tizen.VideoEvent> videoEventsFor(int playerId) => events.stream;

  @override
  Future<int?> create(tizen.DataSource dataSource) async => 1;

  @override
  Future<void> prepare(int playerId) async {}

  @override
  Future<void> play(int playerId) async => log.add('play');

  @override
  Future<void> pause(int playerId) async => log.add('pause');

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    log.add('seek ${position.inSeconds}');
    await holdSeek?.future;
  }

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {
    if (!canSetSpeed) {
      throw PlatformException(code: 'refused');
    }

    log.add('speed $speed');
  }

  @override
  Future<bool> setDisplayGeometry(int playerId, int x, int y, int width, int height) async {
    log.add('picture $x $y $width $height');
    return true;
  }

  @override
  Future<void> dispose(int playerId) async => log.add('dispose');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeTizen player;
  late ValueNotifier<PictureShape> shape;
  late TizenPlayerSession sut;
  setUp(() {
    tizen.VideoPlayerPlatform.instance = player = _FakeTizen();
    shape = ValueNotifier(PictureShape.fit);
    sut = TizenPlayerSession(1, onPicture: (_) {}, shape: shape);
  });

  for (final (name, startBuffer, limit) in [
    ('a film', null, defaultPrepareLimit),
    ('a channel, which may take long to come,', growingStartBuffer, growingWaitLimit),
  ]) {
    testWidgets('gives up on $name in the end', (tester) async {
      final session = await TizenVideoPlayer().open(Uri.parse('http://server/a.m3u8'), startBuffer: startBuffer);
      Object? failure;
      unawaited(session.prepare().then<void>((_) {}, onError: (Object error) => failure = error));

      await tester.pump(limit - const Duration(seconds: 1));
      expect(failure, isNull);
      await tester.pump(const Duration(seconds: 1));

      expect(failure, isA<PlayerException>());
    });
  }

  group('the speed', () {
    test('is normal for every pause and seek, which the player refuses otherwise', () async {
      await sut.play();
      await sut.setSpeed(1.5);
      await sut.seek(const Duration(seconds: 60));
      await sut.pause();
      await sut.play();

      expect(player.log, [
        'play',
        'speed 1.5',
        'speed 1.0',
        'seek 60',
        'speed 1.5',
        'speed 1.0',
        'pause',
        'play',
        'speed 1.5',
      ]);
    });

    test('stays normal when a pause comes during the seek', () async {
      await sut.play();
      await sut.setSpeed(1.5);
      player.holdSeek = Completer();
      final seeking = sut.seek(const Duration(seconds: 60));
      await pumpEventQueue();
      await sut.pause();
      player.holdSeek!.complete();
      await seeking;

      expect(player.log.last, 'pause');
    });

    test('is refused honestly', () async {
      player.canSetSpeed = false;
      await sut.play();

      expect(await sut.setSpeed(1.5), isFalse);
    });
  });

  test('the picture changes shape while it plays, and not after it was closed', () async {
    player.events.add(tizen.VideoEvent(eventType: tizen.VideoEventType.initialized, size: const Size(1920, 800)));
    shape.value = PictureShape.stretch;
    await sut.close();
    shape.value = PictureShape.zoom;

    expect(player.log.where((entry) => entry.startsWith('picture')), hasLength(2));
  });

  group('tizenCapabilities', () {
    for (final (version, limit) in [('5.5', 32), ('6.0', 32), ('6.5', null), ('10.0', null), ('', 32)]) {
      test('allows ${limit ?? 'any number of'} tracks on version "$version"', () {
        expect(tizenCapabilities(version).maxStreams, limit);
      });
    }
  });
}

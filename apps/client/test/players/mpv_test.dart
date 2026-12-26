@Tags(['players'])
library;

import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:client/platform/shared/c_library.dart';
import 'package:client/platform/shared/mpv/mpv.dart';
import 'package:client/platform/shared/mpv/mpv_capabilities.dart';
import 'package:client/platform/shared/mpv/mpv_player.dart';
import 'package:client/platform/shared/mpv/mpv_start.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../harness.dart';
import 'memory_screen.dart';
import 'player_promises.dart';
import 'video_server.dart';

/// Pictures and sound go nowhere, at the pace at which someone would see and hear them.
const _nowhere = {'vo': 'null', 'ao': 'null', 'hwdec': 'no'};

/// How the sound gets out of this computer.
final _sound = switch (Platform.operatingSystem) {
  'windows' => 'wasapi',
  'macos' => 'coreaudio',
  _ => 'alsa',
};

class _BrokenScreen implements MpvScreen {
  @override
  Future<void> attach(Mpv mpv) async => throw const PlayerException('no graphics');

  @override
  void onChange(MpvChanged change) {}

  @override
  void clear() {}
}

void main() {
  final library = Platform.environment['MPV_LIBRARY']!;
  final videos = Directory(Platform.environment['TEST_VIDEOS']!);
  Future<Mpv> open([Map<String, String> options = const {}]) =>
      Mpv.open(() => library, options: {...mpvOptions, ..._nowhere, ...options});

  describePlayer(
    () async => MpvPlayer(await open(), screen: NoScreen(), logger: MemoryLogger()),
    videos: videos,
    handsOutSubtitles: true,
  );

  test('mpv plays nothing where it has nothing to draw on, however the server sends it', () async {
    final sut = MpvPlayer(await open(), screen: _BrokenScreen(), logger: MemoryLogger());

    await expectLater(
      sut.open(Uri.file('${videos.path}/film.mkv')),
      throwsA(isA<PlayerMissing>().having((error) => error.reason, 'reason', 'no graphics')),
    );
  });

  test('mpv takes a film in HDR that says nothing of its light for the brightest there can be', () async {
    final mpv = await open();
    final session = await MpvPlayer(
      mpv,
      screen: NoScreen(),
      logger: MemoryLogger(),
    ).open(Uri.file('${videos.path}/hdr.mkv'));
    addTearDown(session.close);
    await session.prepare();

    expect(double.parse((await mpv.get('video-params/max-luma'))!), 10000);
    expect(double.parse((await mpv.get('video-params/max-cll'))!), 0);
  });

  test('mpv says how many pictures it left out, where the computer is too slow', () async {
    final sut = MpvPlayer(await open(const {'vo-null-fps': '5'}), screen: NoScreen(), logger: MemoryLogger());
    final session = await sut.open(Uri.file('${videos.path}/film.mkv'));
    addTearDown(session.close);
    await session.prepare();
    expect((await session.getPictureWork())!.dropped, 0);

    await session.play();
    await Future<void>.delayed(const Duration(seconds: 2));

    expect((await session.getPictureWork())!.dropped, greaterThan(10));
  });

  group('mpv without an output for sound', () {
    late Mpv mpv;
    Future<PlayerSession> prepare(String name) async {
      mpv = await open({'ao': _sound, 'audio-device': '$_sound/missing'});
      final sut = MpvPlayer(mpv, screen: NoScreen(), logger: MemoryLogger());
      final session = await sut.open(Uri.file('${videos.path}/$name'));
      addTearDown(session.close);
      await session.prepare();
      return session;
    }

    test('keeps the track that someone chose, so that the server has nothing to convert', () async {
      final session = await prepare('film.mkv');

      expect(await session.selectAudio((count) => count - 1), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(await mpv.get('current-tracks/audio/id'), '2');
    });

    test('plays a song to its end', () async {
      final session = await prepare('song.flac');
      final ending = session.events.first;
      await session.play();

      expect(await ending.timeout(const Duration(seconds: 10)), isA<PlayerEnded>());
    });

    if (!Platform.isLinux) {
      // Nothing else can be told what it finds.
      return;
    }

    group('that comes later', () {
      late File outputs;
      late MpvPlayer sut;
      setUp(() async {
        final folder = await Directory.systemTemp.createTemp('sound');
        addTearDown(() => folder.delete(recursive: true));
        // ALSA reads this again whenever it has changed.
        outputs = File('${folder.path}/outputs')..writeAsStringSync('');
        final setVariable = cLibrary
            .lookupFunction<
              Int Function(Pointer<Uint8>, Pointer<Uint8>, Int),
              int Function(Pointer<Uint8>, Pointer<Uint8>, int)
            >('setenv');
        withText('ALSA_CONFIG_PATH', (name) => withText(outputs.path, (path) => setVariable(name, path, 1)));
        sut = MpvPlayer(
          await open(const {'ao': 'alsa', 'audio-device': 'alsa/later'}),
          screen: NoScreen(),
          logger: MemoryLogger(),
          findSoundOutputs: () async => {if (outputs.lengthSync() > 0) 'later'},
        );
      });

      Future<PlayerSession> play({Uri? uri, Duration from = Duration.zero}) async {
        final session = await sut.open(uri ?? Uri.file('${videos.path}/film.mkv'), isGrowing: uri != null);
        addTearDown(session.close);
        await session.prepare(start: from);
        await session.play();
        return session;
      }

      Future<void> waitFor({required bool isThere}) async {
        final watch = Stopwatch()..start();
        while (sut.sound.isThere.value != isThere) {
          expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }

      test('says so, and has sound in the middle of a film', () async {
        expect(sut.sound.isThere.value, isTrue, reason: 'nobody has looked yet');
        await play();
        await waitFor(isThere: false);

        outputs.writeAsStringSync('pcm.later { type null }');

        await waitFor(isThere: true);
      });

      test('comes to its end all the same when that is near', () async {
        final session = await play(from: const Duration(seconds: 17));
        final ending = session.events.first;
        await waitFor(isThere: false);

        outputs.writeAsStringSync('pcm.later { type null }');

        expect(await ending.timeout(const Duration(seconds: 10)), isA<PlayerEnded>());
      });

      test('has sound in a channel, which never has more than the next few seconds, and comes to its end', () async {
        final server = await VideoServer.start(videos);
        addTearDown(server.close);
        final session = await play(uri: server.find('live.m3u8'));
        final ending = session.events.first;
        final making = Timer.periodic(const Duration(milliseconds: 900), (_) => server.pieces++);
        addTearDown(making.cancel);
        await waitFor(isThere: false);

        outputs.writeAsStringSync('pcm.later { type null }');

        await waitFor(isThere: true);
        expect(await ending.timeout(const Duration(seconds: 20)), isA<PlayerEnded>());
      });
    });
  });

  test('mpv fills all it is given to draw in, because the app gives that the right shape', () async {
    final screen = MemoryScreen(library);
    final sut = MpvPlayer(await open(const {'vo': 'libmpv'}), screen: screen, logger: MemoryLogger());
    final session = await sut.open(Uri.file('${videos.path}/white.mkv'));
    addTearDown(session.close);
    await session.prepare();

    final picture = screen.draw(160, 90);

    for (final (x, y) in const [(80, 45), (0, 0), (159, 0), (0, 89), (159, 89)]) {
      expect(picture.brightnessAt(x, y), greaterThan(250), reason: 'at $x, $y');
    }
  });

  final folder = File(library).parent;
  final isOurs = File('${folder.parent.path}/licences/sources.txt').existsSync();
  if (!isOurs) {
    // This is the mpv of the PC. The group cannot be skipped, because all of this only runs with --run-skipped.
    return;
  }

  group('The mpv that comes with the app', () {
    test('has no part that is under the GPL', () async {
      expect(await (await open()).get('mpv-configuration'), contains('-Dgpl=false'));
      for (final (name, version) in [
        ('avcodec', 63),
        ('avfilter', 12),
        ('avformat', 63),
        ('avutil', 61),
        ('swresample', 7),
        ('swscale', 10),
      ]) {
        final file = switch (Platform.operatingSystem) {
          'windows' => '$name-$version.dll',
          'macos' => 'lib$name.$version.dylib',
          _ => 'lib$name.so.$version',
        };
        final read = DynamicLibrary.open(
          '${folder.path}/$file',
        ).lookupFunction<Pointer<Uint8> Function(), Pointer<Uint8> Function()>('${name}_license');
        expect(readText(read()), 'LGPL version 2.1 or later', reason: name);
      }
    });

    test('has all that the app asks servers for, and no more', () async {
      final mpv = await open();
      final sut = mpvCapabilities(mpv.abilities);

      final untold = mpvCapabilities(ownAbilities);
      expect(sut.video.map((video) => video.codec), untold.video.map((video) => video.codec));
      expect(sut.audioCodecs, untold.audioCodecs);
      expect(sut.containers, untold.containers);
      expect(sut.audioContainers, untold.audioContainers);
      expect(sut.video.map((video) => video.codec), containsAll(['h264', 'hevc', 'av1', 'vp9', 'mpeg2video', 'vc1']));
      expect(sut.audioCodecs, containsAll(['aac', 'ac3', 'eac3', 'dts', 'truehd', 'flac', 'opus', 'mp3']));
      final asked = {...sut.video.map((video) => video.codec), ...sut.audioCodecs};
      // FFmpeg makes Theora and the VP6 of Flash out of these.
      expect(mpv.abilities.codecs.difference(asked), {'vp3', 'vp6'});
      expect(await mpv.get('encoder-list'), '[]');
      // For Windows, FFmpeg cannot be built with TLS and without UDP.
      final unasked = ['rtmp', 'rtsp', 'ftp', if (!Platform.isWindows) 'udp'];
      expect((await mpv.get('protocol-list'))!.split(','), isNot(contains(isIn(unasked))));
    });
  });
}

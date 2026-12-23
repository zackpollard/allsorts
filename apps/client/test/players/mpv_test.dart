@Tags(['players'])
library;

import 'dart:ffi';
import 'dart:io';

import 'package:client/platform/shared/c_library.dart';
import 'package:client/platform/shared/mpv/mpv.dart';
import 'package:client/platform/shared/mpv/mpv_capabilities.dart';
import 'package:client/platform/shared/mpv/mpv_player.dart';
import 'package:flutter_test/flutter_test.dart';

import '../harness.dart';
import 'player_promises.dart';

/// Pictures and sound go nowhere, at the pace at which someone would see and hear them.
const _nowhere = {'vo': 'null', 'ao': 'null', 'hwdec': 'no'};

class _NoScreen implements MpvScreen {
  @override
  Future<void> attach(int player) async {}

  @override
  void clear() {}
}

void main() {
  final library = Platform.environment['MPV_LIBRARY']!;
  Future<Mpv> open() => Mpv.open(() => library, options: const {...mpvOptions, ..._nowhere});

  describePlayer(
    () async => MpvPlayer(await open(), screen: _NoScreen(), logger: MemoryLogger()),
    videos: Directory(Platform.environment['TEST_VIDEOS']!),
  );

  final folder = File(library).parent;
  final isOurs = File('${folder.parent.path}/licences/sources.txt').existsSync();
  group('The mpv that comes with the app', skip: isOurs ? null : 'This is the one of the PC', () {
    test('has no part that is under the GPL', () async {
      expect(await (await open()).get('mpv-configuration'), contains('-Dgpl=false'));
      for (final (name, file) in [
        ('avcodec', 'libavcodec.so.63'),
        ('avfilter', 'libavfilter.so.12'),
        ('avformat', 'libavformat.so.63'),
        ('avutil', 'libavutil.so.61'),
        ('swresample', 'libswresample.so.7'),
        ('swscale', 'libswscale.so.10'),
      ]) {
        final read = DynamicLibrary.open(
          '${folder.path}/$file',
        ).lookupFunction<Pointer<Uint8> Function(), Pointer<Uint8> Function()>('${name}_license');
        expect(readText(read()), 'LGPL version 2.1 or later', reason: name);
      }
    });

    test('has all that the app asks servers for, and no more', () async {
      final mpv = await open();
      final sut = mpvCapabilities(mpv.abilities);

      expect(sut.video.map((video) => video.codec), containsAll(['h264', 'hevc', 'av1', 'vp9', 'mpeg2video', 'vc1']));
      expect(sut.audioCodecs, containsAll(['aac', 'ac3', 'eac3', 'dts', 'truehd', 'flac', 'opus', 'mp3']));
      final asked = {...sut.video.map((video) => video.codec), ...sut.audioCodecs};
      // FFmpeg makes Theora and the VP6 of Flash out of these.
      expect(mpv.abilities.codecs.difference(asked), {'vp3', 'vp6'});
      expect(await mpv.get('encoder-list'), '[]');
      expect((await mpv.get('protocol-list'))!.split(','), isNot(contains(anyOf('rtmp', 'rtsp', 'ftp', 'udp'))));
    });
  });
}

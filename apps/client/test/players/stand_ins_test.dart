@Tags(['players'])
library;

import 'dart:ffi';
import 'dart:io';

import 'package:client/platform/shared/mpv/mpv.dart';
import 'package:client/platform/shared/mpv/mpv_player.dart';
import 'package:client/platform/shared/mpv/mpv_start.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../harness.dart';
import 'memory_screen.dart';

/// Has a program to itself, because mpv gets these libraries when it is loaded, for good.
void main() {
  final library = Platform.environment['MPV_LIBRARY']!;
  final folder = Directory('${File(library).parent.path}/stand-ins');
  if (!folder.existsSync()) {
    // This mpv uses those of the system. None of this can be skipped, as it only runs with --run-skipped.
    return;
  }

  test('ALSA fails to name its outputs, as mpv would take any other answer for a list', () {
    final hint = DynamicLibrary.open('${folder.path}/libasound.so.2')
        .lookupFunction<
          Int Function(Int, Pointer<Void>, Pointer<Void>),
          int Function(int, Pointer<Void>, Pointer<Void>)
        >('snd_device_name_hint');

    expect(hint(-1, nullptr, nullptr), isNegative);
  });

  test('mpv plays on a system that has none of the libraries for sound and for decoding', () async {
    for (final name in ['libva.so.2', 'libva-drm.so.2', 'libpulse.so.0', 'libasound.so.2']) {
      DynamicLibrary.open('${folder.path}/$name');
    }
    final mpv = await Mpv.open(
      () => library,
      options: const {...mpvOptions, 'vo': 'null', 'ao': 'pulse,alsa', 'hwdec': 'auto-safe'},
    );
    final sut = MpvPlayer(mpv, screen: NoScreen(), logger: MemoryLogger());

    final session = await sut.open(Uri.file('${Platform.environment['TEST_VIDEOS']}/short.mkv'));
    addTearDown(session.close);
    final ending = session.events.first;
    await session.prepare();
    await session.play();

    expect(await ending.timeout(const Duration(seconds: 10)), isA<PlayerEnded>());
    expect(sut.sound.isThere.value, isFalse);
  });
}

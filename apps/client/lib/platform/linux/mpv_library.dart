import 'dart:ffi';
import 'dart:io';

import 'package:core/core.dart';

import '../shared/mpv/mpv.dart';
import '../shared/mpv/mpv_start.dart';
import 'video_texture.dart';

const _name = 'libmpv.so.2';

/// Libraries that mpv is linked to and that a desktop may lack. Ours have the same functions, which all fail: then the
/// processor decodes, or there is no sound.
const _standIns = ['libva.so.2', 'libva-drm.so.2', 'libpulse.so.0', 'libasound.so.2'];

/// PipeWire answers to the name of PulseAudio. The mpv of a PC has more, and one of them ends the app where there is no
/// sound: OpenAL reports that with a C++ exception, and Flutter's library gets in the way of those.
const _soundOutputs = {'ao': 'pulse,alsa'};

/// Null when there is no mpv that works, and then nothing plays.
Future<Mpv?> openMpv(Logger logger) =>
    startMpv(logger, find: _findLibrary, options: const {..._soundOutputs, ...VideoTexture.options});

/// The one that came with the app, or else that of the system, as while the app is developed.
String _findLibrary() {
  final folder = '${File(Platform.resolvedExecutable).parent.path}/lib';
  if (!File('$folder/$_name').existsSync()) {
    return _name;
  }

  for (final name in _standIns) {
    // Whichever is loaded first is the one that mpv gets.
    if (!_canLoad(name)) {
      _canLoad('$folder/stand-ins/$name');
    }
  }
  return '$folder/$_name';
}

bool _canLoad(String library) {
  try {
    DynamicLibrary.open(library);
    return true;
  } on ArgumentError {
    return false;
  }
}

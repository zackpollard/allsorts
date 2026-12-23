import 'dart:ffi';
import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';

import '../../constants.dart';
import '../shared/mpv/mpv.dart';
import '../shared/mpv/mpv_player.dart';
import 'video_texture.dart';

const _name = 'libmpv.so.2';

/// Libraries that mpv is linked to and that a desktop may lack. Ours have the same functions, which all fail: then the
/// processor decodes, or there is no sound.
const _standIns = ['libva.so.2', 'libva-drm.so.2', 'libpulse.so.0', 'libasound.so.2'];

/// PipeWire answers to the name of PulseAudio. The mpv of a PC has more, and one of them ends the app where there is no
/// sound: OpenAL reports that with a C++ exception, and Flutter's library gets in the way of those.
const _soundOutputs = {'ao': 'pulse,alsa'};

/// Null when there is no mpv that works, and then nothing plays.
Future<Mpv?> openMpv(Logger logger) async {
  try {
    return await Mpv.open(_findLibrary, options: const {...mpvOptions, ..._soundOutputs, ...VideoTexture.options});
  } on MpvProblem catch (error) {
    logger.error('mpv does not start', error);
  } on ArgumentError catch (error) {
    logger.error('There is no mpv', error);
  }
  return null;
}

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

/// The licences of mpv and all that came with it, each below where its source is. Nothing where the app was not built with
/// one of its own. The [folder] is made by `tool/toolchain/player.sh` and `tool/build_linux.sh`.
Stream<LicenseEntry> readPlayerLicences(Directory folder) async* {
  final sources = File('${folder.path}/sources.txt');
  if (!sources.existsSync()) {
    return;
  }

  for (final line in await sources.readAsLines()) {
    final [name, ...facts] = line.split(' ');
    final licence = File('${folder.path}/$name.txt');
    // What is only needed for building has none here.
    if (!licence.existsSync()) {
      continue;
    }

    final change = File('${folder.path}/player_$name.patch');
    yield LicenseEntryWithLineBreaks(
      [name],
      [
        '$name ${facts.first}, ${facts.last}',
        if (change.existsSync())
          'Changed for $appName, as ${change.path} says. How it is built is in player.sh beside that.',
        await licence.readAsString(),
      ].join('\n\n'),
    );
  }
}

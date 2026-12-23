import 'dart:io';

import 'package:core/core.dart';

import '../shared/mpv/mpv.dart';
import '../shared/mpv/mpv_player.dart';
import 'video_texture.dart';

const _name = 'libmpv.so.2';

/// The one that came with the app, or else that of the system, as while the app is developed.
String _findLibrary() {
  final own = '${File(Platform.resolvedExecutable).parent.path}/lib/$_name';
  return File(own).existsSync() ? own : _name;
}

/// Null when there is no mpv that works, and then nothing plays.
Future<Mpv?> openMpv(Logger logger) async {
  try {
    return await Mpv.open(_findLibrary(), options: const {...mpvOptions, ...VideoTexture.options});
  } on MpvProblem catch (error) {
    logger.error('mpv does not start', error);
  } on ArgumentError catch (error) {
    logger.error('There is no mpv', error);
  }
  return null;
}

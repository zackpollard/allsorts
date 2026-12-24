import 'dart:io';

import 'package:core/core.dart';

import '../shared/mpv/mpv.dart';
import '../shared/mpv/mpv_start.dart';
import 'video_layer.dart';

/// The one that comes with the app. Null when it does not work, and then nothing plays.
Future<Mpv?> openMpv(Logger logger) => startMpv(logger, find: _findLibrary, options: VideoLayer.options);

String _findLibrary() => '${File(Platform.resolvedExecutable).parent.parent.path}/Frameworks/libmpv.2.dylib';

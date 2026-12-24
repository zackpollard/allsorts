import 'dart:io';

import 'package:core/core.dart';

import '../shared/mpv/mpv.dart';
import '../shared/mpv/mpv_start.dart';
import 'video_layer.dart';

/// Null when there is no mpv that works, and then nothing plays.
Future<Mpv?> openMpv(Logger logger) => startMpv(logger, find: findMpv, options: VideoLayer.options);

/// The one that came with the app, and no other: what it draws on takes a change of ours. Named with its folder, because
/// Windows would look for it elsewhere too.
String findMpv() => '${File(Platform.resolvedExecutable).parent.path}\\libmpv-2.dll';

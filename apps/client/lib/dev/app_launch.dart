import 'dart:developer';
import 'dart:io';

import '../platform/shared/linux_clock.dart';

/// Where the start of the app is counted from.
enum LaunchPoint {
  /// Someone chose the app.
  launch,

  /// The device made the process.
  process,

  /// The engine was started, before any of our code runs.
  engine,
}

/// Fields of `/proc/<pid>/stat` come after the name of the program, which may have spaces in it.
const _startField = 19;

/// How the names of its first threads begin.
const _engineThreads = 'io.';

/// When all this began, by the clock of [Timeline], as far as the device tells.
Map<LaunchPoint, int> readLaunch() {
  final engine = Directory('/proc/self/task').listSync().map((task) => _readStart(task.path, of: _engineThreads));
  return {
    LaunchPoint.launch: ?readLaunchTime(Platform.environment['APP_START_TIME']),
    LaunchPoint.process: ?_readStart('/proc/self'),
    LaunchPoint.engine: ?engine.nonNulls.fold(null, (first, start) => first == null || start < first ? start : first),
  };
}

/// Samsung's TVs keep a process with .NET ready for whatever app is chosen next. Its age says nothing about ours.
LaunchPoint? findOrigin(Map<LaunchPoint, int> launch, {required String program}) => [
  LaunchPoint.launch,
  if (!program.startsWith('dotnet')) LaunchPoint.process,
  LaunchPoint.engine,
  LaunchPoint.process,
].where(launch.containsKey).firstOrNull;

/// Tizen leaves the moment as `<seconds>/<nanoseconds>`, by the clock of [Timeline]. Seen on a TV with Tizen 6.0.
int? readLaunchTime(String? text) => switch (text?.split('/').map(int.tryParse).toList()) {
  [final int seconds, final int nanoseconds] => seconds * Duration.microsecondsPerSecond + nanoseconds ~/ 1000,
  _ => null,
};

/// When the process or thread at [path] began. Null when its name does not start with [of], or it is over.
int? _readStart(String path, {String of = ''}) {
  final String stat;
  try {
    stat = File('$path/stat').readAsStringSync();
  } on FileSystemException {
    return null;
  }

  if (!stat.startsWith(of, stat.indexOf('(') + 1)) {
    return null;
  }

  final ticks = int.parse(stat.substring(stat.lastIndexOf(')') + 2).split(' ')[_startField]);
  final clock = LinuxClock();
  final age = clock.uptime.inMicroseconds - ticks * (Duration.microsecondsPerSecond ~/ clock.ticksPerSecond);
  return Timeline.now - age;
}

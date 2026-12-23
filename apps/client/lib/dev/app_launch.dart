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

/// The kernel counts in these on every processor.
const _ticksPerSecond = 100;

/// Fields of `/proc/<pid>/stat` come after the name of the program, which may have spaces in it.
const _startField = 19;

/// How the names of its first threads begin.
const _engineThreads = 'io.';

/// When all this began, by the clock of [Timeline], as far as the device tells.
Map<LaunchPoint, int> readLaunch() {
  final engine = Directory('/proc/self/task').listSync().map((task) => _readStart(task.path, of: _engineThreads));
  return {
    LaunchPoint.launch: ?readLaunchTime(Platform.environment['APP_START_TIME'], now: DateTime.now()),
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

/// Tizen leaves the moment as `<seconds>/<microseconds>`, by the time of day.
int? readLaunchTime(String? text, {required DateTime now}) {
  final parts = text?.split('/').map(int.tryParse).nonNulls.toList();
  return parts?.length == 2
      ? Timeline.now - now.microsecondsSinceEpoch + parts!.first * Duration.microsecondsPerSecond + parts.last
      : null;
}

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
  final age = LinuxClock().uptime.inMicroseconds - ticks * (Duration.microsecondsPerSecond ~/ _ticksPerSecond);
  return Timeline.now - age;
}

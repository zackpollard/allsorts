import 'dart:developer';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import '../platform/shared/c_library.dart';
import '../platform/shared/linux_clock.dart';
import '../platform/windows/process_start.dart';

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

/// `PROC_PIDTBSDINFO`, what macOS and iOS tell about a program: how long it is, and where the seconds and microseconds of its
/// start are.
const _appleFacts = (kind: 3, length: 136, seconds: 120, microseconds: 128);

/// When all this began, by the clock of [Timeline], as far as the device tells.
Map<LaunchPoint, int> readLaunch() => switch (Platform.operatingSystem) {
  'macos' || 'ios' => {LaunchPoint.process: ?_readAppleStart()},
  'windows' => {LaunchPoint.process: ?_readWindowsStart()},
  _ => _readLinuxStarts(),
};

Map<LaunchPoint, int> _readLinuxStarts() {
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

int? _readAppleStart() {
  final ask = cLibrary
      .lookupFunction<
        Int Function(Int, Int, Uint64, Pointer<Uint8>, Int),
        int Function(int, int, int, Pointer<Uint8>, int)
      >('proc_pidinfo');
  final (:kind, :length, :seconds, :microseconds) = _appleFacts;
  final facts = allocate(length).cast<Uint8>();
  if (ask(pid, kind, 0, facts, length) != length) {
    return null;
  }

  int read(int at) => ByteData.sublistView(facts.asTypedList(length)).getUint64(at, Endian.host);
  final start = read(seconds) * Duration.microsecondsPerSecond + read(microseconds);
  return Timeline.now - (DateTime.now().microsecondsSinceEpoch - start);
}

int? _readWindowsStart() {
  final start = readProcessStart();
  return start == null ? null : Timeline.now - DateTime.now().difference(start).inMicroseconds;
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
  final clock = LinuxClock();
  final age = clock.uptime.inMicroseconds - ticks * (Duration.microsecondsPerSecond ~/ clock.ticksPerSecond);
  return Timeline.now - age;
}

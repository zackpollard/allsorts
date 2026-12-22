import 'dart:isolate';

/// Above this size, work on the UI thread would drop frames on a TV. Below it, starting an isolate takes longer.
const _backgroundBytes = 32 * 1024;

/// Runs [work] away from the UI thread when it has a lot to go through. [work] may hold only plain data.
Future<T> runHeavy<T>(int bytes, T Function() work) async =>
    bytes < _backgroundBytes ? work() : await Isolate.run(work);

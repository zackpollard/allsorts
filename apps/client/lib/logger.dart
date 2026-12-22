import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'constants.dart';

class ClientLogger implements Logger {
  final journal = Journal();

  /// Receives everything logged. Set by the development bridge.
  void Function(String line)? sink;

  @override
  void debug(String message) => _write(message);

  @override
  void error(String message, [Object? error, StackTrace? stack]) =>
      _write(['ERROR $message', ?error, ?stack].join('\n'));

  /// Mentions pictures that took so long that people saw it.
  void noteFrames(List<FrameTiming> frames) {
    final slow = [...frames.map((frame) => frame.totalSpan).where((time) => time >= slowFrame)]..sort();
    if (slow.isNotEmpty) {
      debug('${slow.length} of ${frames.length} pictures were slow, up to ${slow.last.inMilliseconds} ms');
    }
  }

  void _write(String line) {
    debugPrint(line);
    journal.add(line);
    sink?.call(line);
  }
}

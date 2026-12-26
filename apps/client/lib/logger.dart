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
    final slow = [...frames.where((frame) => frame.totalSpan >= slowFrame)]
      ..sort((a, b) => a.totalSpan.compareTo(b.totalSpan));
    if (slow.isEmpty) {
      return;
    }

    final FrameTiming(:totalSpan, :buildDuration, :rasterDuration) = slow.last;
    final waited = totalSpan - buildDuration - rasterDuration;
    debug(
      '${slow.length} of ${frames.length} pictures were slow, up to ${totalSpan.inMilliseconds} ms '
      '(waited ${waited.inMilliseconds}, built ${buildDuration.inMilliseconds}, '
      'drawn ${rasterDuration.inMilliseconds})',
    );
  }

  void _write(String line) {
    debugPrint(line);
    journal.add(line);
    sink?.call(line);
  }
}

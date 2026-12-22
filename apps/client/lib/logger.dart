import 'package:core/core.dart';
import 'package:flutter/foundation.dart';

class ClientLogger implements Logger {
  /// Receives everything logged. Set by the development bridge.
  void Function(String line)? sink;

  @override
  void debug(String message) => _write(message);

  @override
  void error(String message, [Object? error, StackTrace? stack]) =>
      _write(['ERROR $message', ?error, ?stack].join('\n'));

  void _write(String line) {
    debugPrint(line);
    sink?.call(line);
  }
}

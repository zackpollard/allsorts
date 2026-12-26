import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';

/// What a player is asked for. Closing it ends the wait for all of that at once, whatever it is busy with.
///
/// Each question is forgotten with its answer. `Future.any` with a future for the closing would keep them all until then, and
/// a video is asked twice a second where it is.
class PlayerCalls {
  static const _closed = PlayerException('Closed');

  final _waiting = <Completer<void>>{};
  bool _isClosed = false;

  bool get isClosed => _isClosed;

  @visibleForTesting
  int get waiting => _waiting.length;

  /// Ends as [call] does, or as soon as this is closed. After that nothing is called any more.
  Future<T> run<T>(Future<T> Function() call) {
    if (_isClosed) {
      return Future.error(_closed);
    }

    final answer = Completer<T>.sync();
    _waiting.add(answer);
    Future.sync(call).then(
      (value) => _waiting.remove(answer) ? answer.complete(value) : null,
      onError: (Object error, StackTrace stack) => _waiting.remove(answer) ? answer.completeError(error, stack) : null,
    );
    return answer.future;
  }

  void close() {
    _isClosed = true;
    for (final answer in _waiting) {
      // Whoever closes this is done with that first.
      scheduleMicrotask(() => answer.completeError(_closed));
    }
    _waiting.clear();
  }
}

import 'dart:math';

import '../constants.dart';
import 'capabilities.dart';

/// Works out how much video of a whole file waits in a player that does not say so.
///
/// Such a player takes what it has room for, and leaves the rest waiting in the connection. So as long as something
/// waits there, it is full. Once nothing does, it is the line that is too slow, and the bytes that still come in say
/// for how much longer there is something to show.
class FileGauge {
  /// Up to where the video has come. Unknown until the player is full for the first time, or has nothing left.
  Duration? _supply;
  bool _wasStalled = false;
  ({DateTime at, int received})? _last;

  /// Takes one look, about every [liveStatsRefresh]. [received] counts what reached the device, and [waiting] is what of
  /// it the player did not take yet. [bitrate] is that of the whole file, [length] how long it is, and [speed] how fast
  /// it is played. [isStalled] says that the picture should be moving but is not.
  Duration? measure({
    required DateTime at,
    required int received,
    required int waiting,
    required Duration position,
    required bool isStalled,
    required int bitrate,
    required Duration length,
    required PlayerRoom room,
    double speed = 1,
  }) {
    final last = _last;
    final hasStopped = isStalled && !_wasStalled;
    _last = (at: at, received: received);
    _wasStalled = isStalled;
    if (last == null || !at.isAfter(last.at) || received < last.received) {
      _supply = isStalled ? position : null;
      return isStalled ? Duration.zero : null;
    }

    final seconds = at.difference(last.at).inMicroseconds / Duration.microsecondsPerSecond;
    final bits = (received - last.received) * 8 / lineOverhead;
    // Right after a jump more waits than the player can take at once, although it still has room.
    final isFull = !isStalled && waiting >= fullConnection && bits / seconds < bitrate * 2 * max(1, speed);
    Duration playsFor(double bits) => Duration(microseconds: (bits / bitrate * Duration.microsecondsPerSecond).round());
    final byBytes = playsFor(room.bytes * 8);
    final most = position + (byBytes < room.length ? byBytes : room.length) + playsFor(waiting * 8);
    _supply = switch (_supply) {
      _ when hasStopped => position,
      _ when isFull => most,
      null => null,
      final supply => _limit(supply + playsFor(bits), position, isStalled ? position + restartBuffer : most),
    };
    return switch (_supply) {
      null => null,
      final supply => _limit(supply, position, length) - position,
    };
  }

  static Duration _limit(Duration value, Duration least, Duration most) {
    final capped = value > most ? most : value;
    return capped < least ? least : capped;
  }
}

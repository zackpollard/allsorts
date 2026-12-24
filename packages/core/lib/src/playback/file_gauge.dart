import 'dart:math';

import '../constants.dart';
import 'capabilities.dart';
import 'limit.dart';

/// Works out how much video of a whole file waits in a player that does not say so.
///
/// Such a player takes what it has room for, and leaves the rest waiting in the connection. So as long as something
/// waits there, it is full. Once nothing does, it is the line that is too slow, and the bytes that still come in say
/// for how much longer there is something to show.
class FileGauge {
  /// Up to where the video has come. Unknown until the player is full for the first time, or has nothing left.
  Duration? _supply;
  bool _wasStalled = false;

  /// It has enough, and does not go on all the same.
  bool _isHanging = false;

  /// Since when the count says what cannot be.
  DateTime? _wrongSince;

  /// How much video came since it was known for the last time how much there is. Scenes need more or less than the whole
  /// file does on average, so once this is as much as the player has room for, the count says nothing any more.
  Duration _counted = Duration.zero;
  ({DateTime at, int received, Duration position})? _last;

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
    _last = (at: at, received: received, position: position);
    _wasStalled = isStalled;
    if (last == null || !at.isAfter(last.at) || received < last.received) {
      _isHanging = false;
      _wrongSince = null;
      _supply = isStalled ? position : null;
      return isStalled ? Duration.zero : null;
    }

    final isHeldUp = waiting >= fullConnection;
    _isHanging = isStalled && isHeldUp && (hasStopped || _isHanging);
    final seconds = at.difference(last.at).inMicroseconds / Duration.microsecondsPerSecond;
    final bits = (received - last.received) * 8 / lineOverhead;
    // Right after a jump more waits than the player can take at once, although it still has room.
    final isFull = !isStalled && isHeldUp && bits / seconds < bitrate * fillingRate * max(1, speed);
    Duration playsFor(double bits) => Duration(microseconds: (bits / bitrate * Duration.microsecondsPerSecond).round());
    final byBytes = playsFor(room.bytes * 8);
    final space = byBytes < room.length ? byBytes : room.length;
    final most = position + space + playsFor(waiting * 8);
    final before = _supply;
    final counted = before == null ? null : before + playsFor(bits);
    // A scene can need much more or less than the whole film does on average.
    final isWrong =
        counted != null &&
        !isStalled &&
        !isFull &&
        (counted >= most || counted <= position && position > last.position);
    final wrongSince = _wrongSince = isWrong ? _wrongSince ?? at : null;
    _counted = isFull || isStalled ? Duration.zero : _counted + playsFor(bits);
    _supply = switch (counted) {
      // It had enough to go on, so either the count is wrong or the player.
      final counted? when hasStopped && !_isHanging && counted - position > restartBuffer => null,
      _ when hasStopped && !_isHanging => position,
      _ when isFull => most,
      null => null,
      _ when wrongSince != null && at.difference(wrongSince) >= countDoubt => null,
      _ when _counted > space => null,
      _ => limit(counted, least: position, most: isStalled && !_isHanging ? position + restartBuffer : most),
    };
    return switch (_supply) {
      null => null,
      final supply => limit(supply, least: position, most: length) - position,
    };
  }
}

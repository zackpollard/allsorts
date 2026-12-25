import '../constants.dart';
import 'limit.dart';

/// Counts on from the last time that it was known how much of a finished video waits in a player, with what the video has on
/// average or at most.
///
/// The longer that goes on, the less it is worth as a number to show. It still tells in time that a line is too slow: while
/// the player gets as much as it wants it rests now and then, and then it is known again.
class SupplyGuess {
  /// Up to where the video has come at least.
  Duration _supply = Duration.zero;
  Duration _knownAt = Duration.zero;
  bool _wasResting = false;
  bool _wasStalled = false;
  ({int received, Duration position})? _last;

  /// Whether it was only counted on for so long that the player may have rested unseen. What a server converts has far less
  /// than it may in quiet scenes, and then the count says that nothing is left although there is plenty.
  bool get isOld => _last != null && _last!.position - _knownAt > guessLifetime;

  /// Takes one look, about every [liveStatsRefresh]. [known] is what somebody else is sure of, [received] counts what reached
  /// the device, [bitrate] is what the video needs, and [ahead] how much of it the player holds when it [isResting].
  Duration measure({
    required Duration? known,
    required int received,
    required Duration position,
    required bool isStalled,
    required bool isResting,
    required int bitrate,
    required Duration ahead,
  }) {
    final last = _last;
    // Later in a rest it has less, and when the line is gone that looks the same.
    final isFull = isResting && !_wasResting && !isStalled;
    final isEmpty = isStalled && !_wasStalled || last == null || received < last.received;
    _last = (received: received, position: position);
    _wasResting = isResting;
    _wasStalled = isStalled;
    if (known != null || isEmpty || isFull) {
      _supply = position + (known ?? (isFull ? ahead : Duration.zero));
      _knownAt = position;
    } else {
      final bits = (received - last.received) * 8 / lineOverhead;
      final counted = _supply + Duration(microseconds: (bits / bitrate * Duration.microsecondsPerSecond).round());
      _supply = limit(counted, least: position, most: position + ahead);
    }
    return _supply - position;
  }
}

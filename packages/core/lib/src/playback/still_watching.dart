/// After how long without a sign of life someone is asked whether they are still there.
enum StillWatchingLimit {
  never(Duration.zero),
  short(Duration(minutes: 60)),
  medium(Duration(minutes: 90)),
  long(Duration(minutes: 150)),
  veryLong(Duration(minutes: 240));

  const StillWatchingLimit(this.duration);

  final Duration duration;
}

/// Knows when someone last showed that they are there.
class StillWatching {
  StillWatching({required StillWatchingLimit Function() limit, required DateTime Function() now})
    : _limit = limit,
      _now = now;

  final StillWatchingLimit Function() _limit;
  final DateTime Function() _now;
  late DateTime _touched = _now();

  /// A key was pressed, or something was chosen.
  void touch() => _touched = _now();

  bool get isDue {
    final limit = _limit();
    return limit != StillWatchingLimit.never && _now().difference(_touched) >= limit.duration;
  }
}

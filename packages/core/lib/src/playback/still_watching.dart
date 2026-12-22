/// After how much watching without a sign of life someone is asked whether they are still there.
enum StillWatchingLimit {
  never(episodes: 0, duration: Duration.zero),
  short(episodes: 2, duration: Duration(minutes: 60)),
  medium(episodes: 3, duration: Duration(minutes: 90)),
  long(episodes: 5, duration: Duration(minutes: 150)),
  veryLong(episodes: 8, duration: Duration(minutes: 240));

  const StillWatchingLimit({required this.episodes, required this.duration});

  final int episodes;
  final Duration duration;
}

/// Counts what has been watched in one go.
class StillWatching {
  StillWatching({required StillWatchingLimit Function() limit, required DateTime Function() now})
    : _limit = limit,
      _now = now;

  final StillWatchingLimit Function() _limit;
  final DateTime Function() _now;
  late DateTime _since = _now();
  late DateTime _touched = _since;
  int _episodes = 0;

  /// Someone chose to watch this, so counting starts over.
  void begin() {
    _since = _touched = _now();
    _episodes = 0;
  }

  /// A key was pressed.
  void touch() => _touched = _now();

  void countEpisode() => _episodes++;

  bool get isDue {
    final limit = _limit();
    final now = _now();
    return limit != StillWatchingLimit.never &&
        now.difference(_since) >= limit.duration &&
        (now.difference(_touched) >= limit.duration || _episodes >= limit.episodes);
  }
}

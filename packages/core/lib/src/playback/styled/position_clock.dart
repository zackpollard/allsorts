/// Where a video is at any moment. A player only says so now and then, and in steps, which would make movement stutter.
class PositionClock {
  PositionClock(this._now);

  final DateTime Function() _now;

  /// Where it was at [_since], and how fast it goes from there to come round to what the player says.
  Duration _position = Duration.zero;
  double _rate = 0;
  late DateTime _since = _now();
  Duration _said = Duration.zero;

  /// How fast the video plays, with 0 for not at all.
  double get pace => _pace;
  double _pace = 0;

  /// Up to this much off it goes a little faster or slower until it is right, so that nothing jumps or comes back.
  static const _tolerance = Duration(milliseconds: 250);

  /// How much of the difference is made up for in a second.
  static const _correction = 0.5;

  /// It goes on for this long without a word from the player.
  static const _patience = Duration(seconds: 2);

  Duration get position {
    final passed = _now().difference(_since);
    return _position + (passed > _patience ? _patience : passed) * _rate;
  }

  /// Takes over what the player [said] last, and how fast it plays now.
  void follow(Duration said, {required double pace}) {
    final known = position;
    final difference = said - known;
    final isNews = said != _said;
    if (!isNews && pace == _pace) {
      return;
    }

    final isClose = _pace > 0 && pace > 0 && difference.abs() <= _tolerance;
    _position = isNews && !isClose ? said : known;
    _rate = isNews && isClose ? pace + difference.inMicroseconds / Duration.microsecondsPerSecond * _correction : pace;
    _since = _now();
    _said = said;
    _pace = pace;
  }
}

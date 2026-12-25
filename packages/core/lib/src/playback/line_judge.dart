import 'dart:math';

import '../constants.dart';
import 'live_stats.dart';

/// What a line can be counted on to carry, in bits a second. It may be more, unless it was too slow by then.
typedef LineSpeed = ({int usable, bool isMost, DateTime at});

/// Says when what plays should take less of the line, and when it may take more again, from how it comes in.
///
/// Less before the picture stands still: as soon as what waits to be shown would be used up within [dryLimit]. More once
/// there was room for a while, and only as much as the line has shown to carry. A line that is gone, as in a tunnel, says
/// nothing about how much it carries once it is back. A quality that was too much rests, longer each time, so that it never
/// goes to and fro.
class LineJudge {
  /// Never says more than [most].
  LineJudge({required this.most, required DateTime Function() now}) : _now = now, _changedAt = now();

  final int most;
  final DateTime Function() _now;

  DateTime _changedAt;

  /// Up to here the video comes in as it was before that. Null once the player begins anew somewhere.
  Duration? _oldUpTo;

  /// How long to wait since then before it takes more.
  Duration _rest = firstClimbRest;

  /// From here on it was too much, until then, and how often that was so.
  ({int bitrate, DateTime until})? _tooMuch;
  int _falls = 0;

  /// Null until the line has shown it.
  LineSpeed? get speed => _speed;
  LineSpeed? _speed;

  /// The one of [steps], which are limits with the best first, that is better by now than [current]. Null to leave it.
  /// [isMade] by the server, a video never needs more than [current], and a file does now and then. [left] is how much of
  /// it is still to come, watched at this [speed]. Where the change [isSeen], because the picture is gone for a moment, it
  /// has to be worth that. So has the one to [whole], which is what the file itself takes where only that is seen.
  int? choose(
    List<LiveSample> looks, {
    required Iterable<int> steps,
    required int current,
    required bool isMade,
    required Duration left,
    required double speed,
    required bool isSeen,
    int? whole,
  }) {
    final cut = looks.lastIndexWhere((look) => look.incoming == null || look.loaded == null);
    if (cut >= 0 && looks[cut].at.isAfter(_changedAt)) {
      _oldUpTo = null;
    }
    final known = looks.sublist(cut + 1)
      ..removeWhere((look) => !look.at.isAfter(_changedAt) || look.loaded! < (_oldUpTo ?? Duration.zero));
    if (known.length < _fewest || known.last.buffered! >= left - _nearly) {
      return null;
    }

    // The look at which something came again has part of the time without.
    final steady = known.skip(known.lastIndexWhere(_isQuiet) + 2).toList();
    final recent = _lastOf(steady, judgedSpan);
    final isEnough = isMade && recent.isNotEmpty && _average(recent) >= current * speed * _spare;
    if (!isEnough &&
        recent.length >= _fewest &&
        _isRunningDry(recent, speed: speed, limit: isSeen ? seenDryLimit : dryLimit)) {
      final usable = (_average(recent) * tightSpeed).round();
      _speed = (usable: usable, isMost: true, at: known.last.at);
      noteFall(from: current);
      _oldUpTo = isSeen ? null : known.last.loaded! + pieceLength;
      final lower = steps.where((step) => step < current);
      return lower.where((step) => step <= min(usable, current * qualityDrop)).firstOrNull ?? lower.lastOrNull;
    }

    if (_lastOf(known, roomSpan).any((look) => look.buffered! < roomLimit)) {
      return null;
    }

    final shown = _findSpeed(_lastOf(known, shownSpan));
    _speed = (
      usable: [(shown * usableSpeed).round(), current, ?_speed?.usable].reduce(max),
      isMost: false,
      at: known.last.at,
    );
    // Only the first time: a line that goes to and fro has plenty now and then.
    if (_tooMuch case (:final bitrate, until: _) when _falls == 1 && bitrate <= shown * plentySpeed) {
      _tooMuch = null;
    }
    final waited = _now().difference(_changedAt);
    if (waited < (isSeen ? seenClimbRest : _rest)) {
      return null;
    }

    bool isBetter(int step) => step > current && step <= most && _isAllowed(step);
    final better = steps.where(isBetter);
    final isWorthIt = whole != null && isBetter(whole) && current <= whole * qualityDrop && waited >= seenClimbRest;
    // After a while with room, the next one is worth a try with less to spare, as long as nobody sees that.
    final next =
        better.where((step) => step <= shown * (isSeen ? seenSpeed : usableSpeed)).firstOrNull ??
        better.where((step) => step <= shown * tightSpeed && !isSeen && waited >= tryRest).lastOrNull ??
        (isWorthIt && whole <= shown * seenSpeed ? whole : null);
    if (next != null) {
      _changedAt = _now();
      _oldUpTo = isSeen ? null : known.last.loaded! + pieceLength;
      _rest = climbRest;
    }
    return next;
  }

  /// [from] was too much for the line.
  void noteFall({required int from}) {
    noteOpening();
    _rest = fallRest;
    _tooMuch = (bitrate: from, until: _now().add(tooMuchRest * pow(2, min(_falls++, mostDoublings))));
  }

  /// The player begins anew, so what came in until now belongs to another one.
  void noteOpening() {
    _changedAt = _now();
    _oldUpTo = null;
  }

  static const _fewest = 4;
  static const _nearly = Duration(seconds: 2);

  /// Something has to come in for so many looks altogether to tell how fast it does.
  static const _leastBusy = 0.2;

  /// A piece hardly ever begins and ends with a look, so at the ends of a row of them about this much is without.
  static const _unseen = 0.5;

  /// How much more than the video itself comes in with it.
  static const _spare = 1.1;

  /// Pieces do not come evenly, so less than this may be missing for a moment and means nothing.
  static const _least = Duration(seconds: 1);

  static bool _isQuiet(LiveSample look) => look.incoming! <= restingRate;

  bool _isAllowed(int step) => switch (_tooMuch) {
    (:final bitrate, :final until) => step < bitrate || !_now().isBefore(until),
    null => true,
  };

  /// Whether so much less comes in than is watched that nothing will be left soon, of [looks] at which something always
  /// comes. A picture that stands still changes nothing about that.
  static bool _isRunningDry(List<LiveSample> looks, {required double speed, required Duration limit}) {
    final passed = _secondsOf(looks.last.at.difference(looks.first.at));
    final lost = speed - _secondsOf(looks.last.loaded! - looks.first.loaded!) / passed;
    return lost * passed >= _secondsOf(_least) && _secondsOf(looks.last.buffered!) < _secondsOf(limit) * lost;
  }

  /// What the line carries while something comes in. Once the player is full it fetches a piece now and then, and rests in
  /// between.
  static double _findSpeed(List<LiveSample> looks) {
    final isKnown = looks.any((look) => look.busy != null);
    final time = isKnown ? looks.fold(0.0, (sum, look) => sum + (look.busy ?? 0)) : _guessBusy(looks);
    return time < _leastBusy ? 0 : _average(looks) * looks.length / time;
  }

  /// For players that do not say how long something came in.
  static double _guessBusy(List<LiveSample> looks) {
    if (!looks.any(_isQuiet)) {
      return looks.length.toDouble();
    }

    var time = 0.0;
    var row = 0;
    for (final look in [...looks, null]) {
      if (look != null && !_isQuiet(look)) {
        row++;
      } else if (row > 0) {
        time += row - _unseen;
        row = 0;
      }
    }
    return time;
  }

  static double _average(List<LiveSample> looks) => looks.fold(0, (sum, look) => sum + look.incoming!) / looks.length;

  static List<LiveSample> _lastOf(List<LiveSample> looks, Duration span) =>
      looks.where((look) => looks.last.at.difference(look.at) <= span).toList();

  static double _secondsOf(Duration time) => time.inMicroseconds / Duration.microsecondsPerSecond;
}

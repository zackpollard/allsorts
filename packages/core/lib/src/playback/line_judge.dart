import 'dart:math';

import '../constants.dart';
import 'live_stats.dart';

/// What a line can be counted on to carry, in bits a second. It may be more, unless it was too slow by then.
typedef LineSpeed = ({int usable, bool isMost, DateTime at});

/// What it takes to have another quality ready for a player that is opened again for it: how long the server works on that,
/// and how many bits come in besides the video itself.
typedef ChangeCost = ({Duration work, int bits});

/// Says when what plays should take less of the line, and when it may take more again, from how it comes in.
///
/// Less before the picture stands still: as soon as what waits to be shown would be used up within [dryLimit], or by the
/// time that a player which is opened again has the other quality ready. More once
/// there was room for a while, and only as much as the line has shown to carry. A line that is gone, as in a tunnel, says
/// nothing about how much it carries once it is back. A quality that was too much rests, longer each time, so that it never
/// goes to and fro.
///
/// Whoever asks says what came of each answer, because a change takes a while and the line may be another one by then.
class LineJudge {
  /// Never says more than [most].
  LineJudge({required this.most, required DateTime Function() now})
    : _now = now,
      _changedAt = now(),
      _judgedFrom = now();

  final int most;
  final DateTime Function() _now;

  DateTime _changedAt;

  /// What came in before that says nothing about now.
  DateTime _judgedFrom;

  /// What was chosen last, until it is known whether it comes to that.
  ({int from, bool isLess, Duration? oldUpTo})? _chosen;

  /// When a change was given up last.
  DateTime? _givenUpAt;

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
  /// it is still to come, watched at this [speed]. Where the change has a [cost], the picture is gone for a moment, so it has
  /// to be worth that. So has the one to [whole], which is what the file itself takes where only that is seen.
  ///
  /// After each answer follows [noteChange] or [noteGivenUp].
  int? choose(
    List<LiveSample> looks, {
    required Iterable<int> steps,
    required int current,
    required bool isMade,
    required Duration left,
    required double speed,
    required ChangeCost? cost,
    int? whole,
  }) {
    final isSeen = cost != null;
    final cut = looks.lastIndexWhere((look) => look.incoming == null || look.loaded == null);
    if (cut >= 0 && looks[cut].at.isAfter(_changedAt)) {
      _oldUpTo = null;
    }
    final known = looks.sublist(cut + 1)
      ..removeWhere((look) => !look.at.isAfter(_judgedFrom) || look.loaded! < (_oldUpTo ?? Duration.zero));
    if (known.length < _fewest || known.last.least! >= left - _nearly) {
      return null;
    }

    // The look at which something came again has part of the time without.
    final steady = known.skip(known.lastIndexWhere(_isQuiet) + 2).toList();
    final last = _lastOf(steady, judgedSpan);
    final recent = isSeen ? _skipFull(last, of: looks) : last;
    final isEnough = isMade && recent.isNotEmpty && _average(recent) >= current * speed * _spare;
    if (!isEnough && recent.length >= _fewest) {
      final rate = _average(recent);
      final usable = (rate * tightSpeed).round();
      final lower = steps.where((step) => step < current);
      final next = lower.where((step) => step <= min(usable, current * qualityDrop)).firstOrNull ?? lower.lastOrNull;
      double findReserve(double lost) => cost == null
          ? _secondsOf(dryLimit) * lost
          : _findReserve(cost, next: next ?? current, rate: rate, lost: lost, speed: speed);
      if (_isRunningDry(recent, speed: speed, rate: rate / current, findReserve: findReserve)) {
        _speed = (usable: usable, isMost: true, at: known.last.at);
        if (next != null) {
          _chosen = (from: current, isLess: true, oldUpTo: isSeen ? null : known.last.loaded! + pieceLength);
        }
        return next;
      }
    }

    if (_lastOf(known, roomSpan).any((look) => look.least! < roomLimit)) {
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
    final isTooSoon = _givenUpAt != null && _now().difference(_givenUpAt!) < tryRest;
    if (isTooSoon || waited < (isSeen ? seenClimbRest : _rest)) {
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
      _chosen = (from: current, isLess: false, oldUpTo: isSeen ? null : known.last.loaded! + pieceLength);
    }
    return next;
  }

  /// The quality that was chosen last comes now, unless the player began anew since.
  void noteChange() {
    final chosen = _chosen;
    if (chosen == null) {
      return;
    }

    if (chosen.isLess) {
      noteFall(from: chosen.from);
    } else {
      noteOpening();
      _rest = climbRest;
    }
    _oldUpTo = chosen.oldUpTo;
  }

  /// The one that was chosen last does not come. What plays was not too much for the line then, and the next try waits a
  /// little, because the server begins to convert for each.
  void noteGivenUp() {
    _chosen = null;
    _judgedFrom = _givenUpAt = _now();
  }

  /// [from] was too much for the line.
  void noteFall({required int from}) {
    noteOpening();
    _rest = fallRest;
    _tooMuch = (bitrate: from, until: _now().add(tooMuchRest * pow(2, min(_falls++, mostDoublings))));
  }

  /// The player begins anew, so what came in until now belongs to another one.
  void noteOpening() {
    _chosen = null;
    _changedAt = _judgedFrom = _now();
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

  /// A player that is full holds this much of a video at least, and up to [_full] less than its most now and then.
  static const _leastFull = Duration(seconds: 10);
  static const _full = Duration(seconds: 1);

  /// Pieces do not come evenly, so less than this may be missing for a moment and means nothing.
  static const _least = Duration(seconds: 1);

  static bool _isQuiet(LiveSample look) => look.incoming! <= restingRate;

  bool _isAllowed(int step) => switch (_tooMuch) {
    (:final bitrate, :final until) => step < bitrate || !_now().isBefore(until),
    null => true,
  };

  /// How many seconds have to wait to be shown for another quality to be ready before they are gone, on a line that carries
  /// [rate] while [lost] seconds of what waits are used up with every second. What comes in for the change takes half of the
  /// line from what plays.
  static double _findReserve(
    ChangeCost cost, {
    required int next,
    required double rate,
    required double lost,
    required double speed,
  }) {
    final loading = (cost.bits + next * _secondsOf(pieceLength * piecesBeforeChange)) / (rate / 2);
    final reserve = lost * _secondsOf(cost.work) + (speed + lost) / 2 * loading + _secondsOf(_least);
    return min(reserve, _secondsOf(mostReserve));
  }

  /// Whether what plays gets by with what comes in after all, although the first pieces of another quality came in beside it.
  static bool keepsUp(List<LiveSample> looks, {required double speed}) {
    final recent = looks.sublist(max(0, looks.length - _fewest));
    if (recent.length < _fewest || recent.any((look) => look.loaded == null)) {
      return false;
    }

    final (first, last) = (recent.first, recent.last);
    return last.least! > nearlyDry && last.loaded! - first.loaded! >= last.at.difference(first.at) * speed;
  }

  /// The part of [recent] in which more could have come. A player that had as much as it ever has [of] this video took no
  /// more than it needed.
  static List<LiveSample> _skipFull(List<LiveSample> recent, {required List<LiveSample> of}) {
    final most = of.fold(Duration.zero, (most, look) => look.least != null && look.least! > most ? look.least! : most);
    return most < _leastFull
        ? recent
        : recent.sublist(recent.lastIndexWhere((look) => look.least! >= most - _full) + 1);
  }

  /// Whether so much less comes in than is watched that not enough will be left soon, of [looks] at which something always
  /// comes: [rate] seconds of the video with every second. A picture that stands still changes nothing about that.
  static bool _isRunningDry(
    List<LiveSample> looks, {
    required double speed,
    required double rate,
    required double Function(double lost) findReserve,
  }) {
    final passed = _secondsOf(looks.last.at.difference(looks.first.at));
    final came = looks.last.loaded! - looks.first.loaded!;
    // Where only a guess says how much there is, it is wrong as soon as it says that nothing is left. What came is not.
    final isGuess = looks.last.buffered == null && looks.last.least == Duration.zero;
    final lost = speed - (isGuess ? rate : _secondsOf(came) / passed);
    return lost * passed >= _secondsOf(_least) && _secondsOf(looks.last.least!) < findReserve(lost);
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

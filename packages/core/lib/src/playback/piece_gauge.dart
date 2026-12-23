import 'dart:math';

import '../constants.dart';
import 'capabilities.dart';

/// Works out how much of a finished video waits in a player that loads it in pieces and does not say so.
///
/// Bytes are counted from one look to the next, but how many a scene needs is only a guess. Two things put that right:
/// such a player loads whole pieces, and asks for the next one when it has [PlayerRoom.pieces] left. So when one begins
/// to come after a rest at about that moment, it is known which one it is. A piece that comes at any other moment was
/// held up on its way.
class PieceGauge {
  /// [starts] is where the pieces begin, and [length] how long the video is.
  PieceGauge({required List<Duration> starts, required Duration length}) : _borders = [...starts, length];

  /// Where pieces begin and end.
  final List<Duration> _borders;

  /// Up to where the video has come: at least, at most, and most likely. Null while nobody can say.
  _Supply? _supply;
  int? _bitrate;
  bool _isResting = false;
  bool _wasStalled = false;
  _Look? _last;

  /// Something began to come that is not large enough yet to be a piece: the last look before it, and what was there.
  ({_Look look, _Supply? supply})? _next;

  /// The newest pieces of which it is certain when they began to come.
  final _known = <_Start>[];

  /// Pieces that came one after another, each when it was due. It takes some of them to be certain.
  final _run = <_Start>[];

  /// Takes one look, about every [liveStatsRefresh]. [received] counts what reached the device. [bitrate] is a first
  /// guess. [isStalled] says that the picture should be moving but is not. The server has the video ready up to
  /// [made], if that is known.
  Duration? measure({
    required DateTime at,
    required int received,
    required Duration position,
    required bool isStalled,
    required int? bitrate,
    required Duration ahead,
    Duration? made,
  }) {
    final last = _last;
    final look = _last = (at: at, received: received, position: position);
    final hasStopped = isStalled && !_wasStalled;
    _wasStalled = isStalled;
    final isFresh =
        last == null || !at.isAfter(last.at) || received < last.received || at.difference(last.at) > liveStatsGap;
    if (isFresh || hasStopped) {
      _known.clear();
      _supply = isStalled ? (least: position, most: position, likely: position) : null;
      _next = null;
      _run.clear();
      _isResting = false;
    } else {
      _count(last, look, bitrate, ahead);
    }

    final supply = _supply;
    if (supply == null || supply.most < position) {
      // It goes on without anything left, so the count was wrong.
      _supply = null;
      return null;
    }

    final most = [
      _borders[_findBorder(position + ahead + pieceDelay)],
      if (isStalled) position + restartBuffer,
      ?made,
    ].reduce(_least);
    final limited = _supply = (
      least: _limit(supply.least, position, most),
      most: _limit(supply.most, position, most),
      likely: _limit(supply.likely, position, most),
    );
    return _isCertain(limited) ? limited.likely - position : null;
  }

  void _count(_Look last, _Look look, int? guess, Duration ahead) {
    final seconds = look.at.difference(last.at).inMicroseconds / Duration.microsecondsPerSecond;
    if (_countBits(last.received, look.received) / seconds < restingRate) {
      _isResting = true;
      return;
    }

    final supply = _supply;
    if (_isResting) {
      _next = (look: last, supply: supply);
    }
    _isResting = false;
    _supply = supply == null ? null : _add(supply, _countBits(last.received, look.received), guess);
    final next = _next;
    final enough = min(leastPiece, (_bitrate ?? guess ?? leastPiece * 8) ~/ 8);
    if (next != null && look.at.difference(next.look.at) > pieceHurry) {
      _next = null;
    } else if (next != null && look.received - next.look.received >= enough) {
      _next = null;
      _recognise(next.look, next.supply, look, ahead, guess);
    }
  }

  ({double busy, double quiet, Duration doubt}) get _scenes => _bitrate == null ? guessedScenes : knownScenes;

  bool _isCertain(_Supply supply) => supply.most - supply.least <= _scenes.doubt;

  /// How long [bits] can be watched. Scenes need more or less than usual, and what is only a guess can be far off.
  _Supply? _add(_Supply supply, double bits, int? guess) {
    final bitrate = _bitrate ?? guess;
    if (bitrate == null) {
      return null;
    }

    final (:busy, :quiet, doubt: _) = _scenes;
    return (
      least: supply.least + _playsFor(bits, bitrate * busy),
      most: supply.most + _playsFor(bits, bitrate * quiet),
      likely: supply.likely + _playsFor(bits, bitrate.toDouble()),
    );
  }

  /// Finds out which piece began to come between the looks [from] and [to], where [supply] was there before.
  void _recognise(_Look from, _Supply? supply, _Look to, Duration ahead, int? guess) {
    final due = from.position + (to.position - from.position) ~/ 2 + ahead;
    _Start begin(int index) {
      final border = _borders[min(index, _borders.length - 1)];
      return (index: index, received: from.received, delay: border - due);
    }

    bool isDue(_Start start) => start.index < _borders.length - 1 && start.delay.abs() <= pieceDelay;
    bool isLike(_Start start, _Start earlier) => isDue(start) && (start.delay - earlier.delay).abs() <= pieceDrift;
    bool isPossible(_Start start) =>
        supply == null ||
        _borders[start.index] >= supply.least - pieceDoubt && _borders[start.index] <= supply.most + pieceDoubt;

    if (_known.lastOrNull case final last? when isLike(begin(last.index + 1), last)) {
      return _settle([begin(last.index + 1)], to, guess);
    }
    if (supply != null && _isCertain(supply)) {
      final nearest = begin(_findNearest(supply.likely));
      if (isDue(nearest) && (_borders[nearest.index] - supply.likely).abs() <= pieceDoubt) {
        return _settle([nearest], to, guess);
      }
    }

    // The count says something else or nothing. It is wrong when several pieces come when they are due.
    if (_run.isNotEmpty && isLike(begin(_run.last.index + 1), _run.first)) {
      _run.add(begin(_run.last.index + 1));
    } else {
      final nearest = begin(_findNearest(due));
      _run
        ..clear()
        ..addAll([if (isDue(nearest)) nearest]);
    }
    if (_run.isNotEmpty &&
        _borders[_run.last.index] - _borders[_run.first.index] >= pieceRun * (isPossible(_run.last) ? 1 : 2)) {
      _settle(_run, to, guess);
    }
  }

  /// Everything before the last of [starts] has come, and of that one what came up to [look].
  void _settle(List<_Start> starts, _Look look, int? guess) {
    if (_known.isNotEmpty && _known.last.index >= starts.first.index) {
      _known.clear();
    }
    _known.addAll(starts);
    _run.clear();
    while (_known.length > 2 && _borders[_known.last.index] - _borders[_known[1].index] >= pieceAverage) {
      _known.removeAt(0);
    }
    final (first, last) = (_known.first, _known.last);
    if (last.index > first.index) {
      final played = _borders[last.index] - _borders[first.index];
      final bits = _countBits(first.received, last.received);
      _bitrate = (bits * Duration.microsecondsPerSecond / played.inMicroseconds).round();
    }
    final border = _borders[last.index];
    _supply = _add((least: border, most: border, likely: border), _countBits(last.received, look.received), guess);
  }

  /// Which piece begins closest to a moment.
  int _findNearest(Duration moment) {
    final after = _findBorder(moment);
    return after > 0 && moment - _borders[after - 1] <= _borders[after] - moment ? after - 1 : after;
  }

  /// The first border that is not before [moment], or the last one there is.
  int _findBorder(Duration moment) {
    var (first, last) = (0, _borders.length - 1);
    while (first < last) {
      final middle = (first + last) ~/ 2;
      _borders[middle] < moment ? first = middle + 1 : last = middle;
    }
    return first;
  }

  static Duration _least(Duration a, Duration b) => a < b ? a : b;

  static Duration _limit(Duration value, Duration least, Duration most) => value < least ? least : _least(value, most);

  static double _countBits(int from, int to) => (to - from) * 8 / lineOverhead;

  static Duration _playsFor(double bits, double bitrate) =>
      Duration(microseconds: (bits / bitrate * Duration.microsecondsPerSecond).round());
}

typedef _Supply = ({Duration least, Duration most, Duration likely});

typedef _Look = ({DateTime at, int received, Duration position});

/// When a piece began to come: what had come in before it, and how long after the moment it was due.
typedef _Start = ({int index, int received, Duration delay});

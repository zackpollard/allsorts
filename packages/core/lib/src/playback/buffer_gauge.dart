import '../constants.dart';
import 'growing_list.dart';

/// Works out how much video waits in a player that does not say so, from the bytes that reach the device.
///
/// Such a player loads whole pieces, one after another, and rests in between. So whenever nothing comes in it holds
/// whole pieces, and that puts right what counting bytes got wrong.
class BufferGauge {
  /// Up to where the player has the video. Unknown until it rests for the first time, or has nothing left.
  Duration? _supply;
  ({DateTime at, int received, Duration position})? _last;

  /// Takes one look, about every [liveStatsRefresh]. [bitrate] is what the video in [list] has, which was read at
  /// [listedAt]. [piecesAhead] is how many of its longest pieces the player loads before it rests, and [isNewestLoaded]
  /// whether it had the time to load the newest piece as well.
  Duration? measure({
    required DateTime at,
    required int received,
    required Duration position,
    required GrowingList list,
    required DateTime listedAt,
    required int? bitrate,
    required int piecesAhead,
    required bool isNewestLoaded,
  }) {
    final last = _last;
    _last = (at: at, received: received, position: position);
    if (last == null || !at.isAfter(last.at) || received < last.received || list.count == 0) {
      _supply = null;
      return null;
    }

    // Nobody can have loaded what was not there yet.
    if (_supply case final supply? when supply > list.length && !listedAt.isBefore(last.at)) {
      _supply = list.length;
    }
    final seconds = at.difference(last.at).inMicroseconds / Duration.microsecondsPerSecond;
    final bits = (received - last.received) * 8 / lineOverhead - _weighLists(list) * seconds;
    if (bits / seconds < restingRate) {
      _supply = _settle(list, position + list.longest * piecesAhead, isNewestLoaded: isNewestLoaded);
    } else if (_supply case final Duration supply when bitrate != null) {
      _supply = supply + Duration(microseconds: (bits / bitrate * Duration.microsecondsPerSecond).round());
    } else if (position == last.position) {
      _supply = position;
    }
    // A player never lacks what it is showing.
    if (_supply case final supply? when supply < position) {
      _supply = position;
    }
    return switch (_supply) {
      final supply? => supply - position,
      null => null,
    };
  }

  /// The end of the piece after which the player rests.
  Duration _settle(GrowingList list, Duration full, {required bool isNewestLoaded}) {
    final offered = isNewestLoaded ? list.length : list.startOf(list.count - 1);
    final least = full < offered ? list.borderAfter(full) : offered;
    final most = list.borderAfter(full + list.longest);
    return switch (_supply) {
      null => least,
      // The player is ahead of us, with a piece that our own list does not show yet.
      final supply when supply > list.length + list.longest ~/ 4 => supply,
      final supply => _limit(list.borderNear(supply), least, most),
    };
  }

  static Duration _limit(Duration value, Duration least, Duration most) {
    final capped = value > most ? most : value;
    return capped < least ? least : capped;
  }

  /// Bits per second for the list itself, which holds all pieces since the beginning. The player reads all of it again
  /// and again. We may get by with what is new.
  double _weighLists(GrowingList list) {
    final byPlayer = list.weight * 2 / list.longest.inMilliseconds;
    final byUs = list.lastWeight / growingListQuickLifetime.inMilliseconds;
    return (byPlayer + byUs) * 8 * Duration.millisecondsPerSecond;
  }
}

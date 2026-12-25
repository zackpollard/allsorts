import 'dart:math';

import '../constants.dart';
import 'growing_list.dart';
import 'player.dart';

/// The first pieces of a video in another quality, fetched while the one before it still plays. A player that is opened
/// again for that finds them on this device, so all that is seen of it is the player that closes and opens.
///
/// They have to be the right ones: the picture has moved on by the time that they are here, and pieces that were already
/// passed are of no use.
class NextPieces {
  /// The first of them is the one of [list] that is on at [from]. A player needs [count] of them to begin with.
  NextPieces({
    required this.list,
    required PlaylistRelay relay,
    required Duration from,
    this.count = piecesBeforeChange,
  }) : _relay = relay,
       _first = max(0, list.indexAt(from));

  final WholeList list;
  final int count;
  final PlaylistRelay _relay;
  int _first;

  /// By their place in the list. Null while it is only asked for.
  final _pieces = <int, PieceAhead?>{};
  final _whole = <int>{};
  bool _isDropped = false;

  /// Whether the server or the line does not hand them out, so that there is nothing to wait for.
  bool get hasFailed => _hasFailed;
  bool _hasFailed = false;

  /// What came in for them until now, in bytes.
  int get received => _received + _pieces.values.nonNulls.fold(0, (sum, piece) => sum + piece.received);
  int _received = 0;

  /// The same list, with the addresses on this device of those that are here. With [from], it begins with the piece there.
  String write({Duration from = Duration.zero}) => list.write(
    from: from,
    instead: {
      for (final MapEntry(:key, :value) in _pieces.entries)
        if (value != null) list.pieces[key].uri: value.address,
    },
  );

  /// Fetches what a player will want that takes over from here on, one piece after another. Where the picture [isStuck], it
  /// never gets to the first of them.
  void follow(Duration position, {required bool isStuck}) {
    final at = max(0, list.indexAt(position));
    if (isStuck) {
      _first = min(_first, at);
    }
    for (final index in _whole.where((index) => index < at - 1).toList()) {
      _whole.remove(index);
      _drop(_pieces.remove(index));
    }
    final wanted = _findWanted(position).where((index) => !_whole.contains(index)).firstOrNull;
    if (wanted != null && !_pieces.containsKey(wanted) && _whole.length == _pieces.length && !_hasFailed) {
      _fetch(wanted);
    }
  }

  /// Whether a player that takes over from here on has enough to begin with.
  bool isReady(Duration position) =>
      hasFailed || (position >= list.pieces[_first].start && _findWanted(position).every(_whole.contains));

  /// Where a player begins that takes over right now: at most a whole piece earlier than it has to. Null where nothing has
  /// come for that.
  Duration? findStart(Duration position) {
    final at = list.indexAt(position);
    final begun = [
      for (final MapEntry(:key, :value) in _pieces.entries)
        if ((value?.received ?? 0) > 0 && key <= at && key >= at - 1) key,
    ];
    return begun.isEmpty ? null : list.pieces[begun.reduce(max)].start;
  }

  /// Gives back the room that they take once the picture is past them.
  void leave(Duration position) {
    if (_pieces.isNotEmpty && position > list.pieces[_pieces.keys.reduce(max)].end) {
      drop();
    }
  }

  void drop() {
    _isDropped = true;
    _pieces.values.forEach(_drop);
    _pieces.clear();
  }

  void _drop(PieceAhead? piece) {
    _received += piece?.received ?? 0;
    piece?.drop();
  }

  Iterable<int> _findWanted(Duration position) {
    final next = max(_first, list.indexAt(position));
    return [for (var index = next; index < min(next + count, list.pieces.length); index++) index];
  }

  Future<void> _fetch(int index) async {
    _pieces[index] = null;
    try {
      final piece = await _relay.fetch(list.pieces[index].uri);
      if (_isDropped) {
        return piece.drop();
      }

      _pieces[index] = piece;
      await piece.whole;
      _whole.add(index);
    } on PlayerException {
      _hasFailed = true;
    }
  }
}

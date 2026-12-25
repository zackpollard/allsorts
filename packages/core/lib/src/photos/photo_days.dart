import 'package:jellyfin_api/jellyfin_api.dart';

import '../library/paged_list.dart';
import 'photos.dart';

/// One line of a list of photos.
sealed class PhotoLine {
  const PhotoLine(this.start);

  /// The place in the list of the first picture in it, or of the first one below it.
  final int start;
}

/// Says when the pictures below it were taken.
class DayLine extends PhotoLine {
  const DayLine(super.start, {required this.day});

  /// Null where nobody wrote it down.
  final DateTime? day;
}

/// Pictures side by side.
class PictureLine extends PhotoLine {
  const PictureLine(super.start, {required this.count});

  final int count;
}

/// Puts the pictures of a list below the days they were taken on.
///
/// Where a day begins is only known once everything before it has been there. So this goes on from the start of the list
/// without a gap, and past what is known it has only some empty places, which have the list load what comes next. It keeps
/// the days, because the list lets go of pictures that are far away.
class PhotoDays {
  PhotoDays(this._items, {required bool hasDays, required int ahead}) : _hasDays = hasDays, _ahead = ahead {
    read();
  }

  final PagedList<BaseItemDto> _items;

  /// Whether the list goes by time. In any other order the pictures follow each other without a word between them.
  final bool _hasDays;

  /// How many empty places there are at most.
  final int _ahead;

  /// Where something else begins.
  final _breaks = <({int start, DateTime? day, bool isNamed})>[];

  /// How many pictures from the start on were there.
  int get known => _known;
  int _known = 0;

  /// How many places there are, with the empty ones.
  int get count => (_items.total ?? 0).clamp(0, _known + _ahead);

  /// Takes what has arrived since the last time. Returns whether that was anything.
  bool read() {
    final before = _known;
    for (var item = _items[_known]; item != null; item = _items[_known]) {
      final next = (
        start: _known,
        day: _hasDays && !item.isPhotoFolder ? item.takenDay : null,
        isNamed: _hasDays && !item.isPhotoFolder,
      );
      final last = _breaks.lastOrNull;
      if (last == null || last.day != next.day || last.isNamed != next.isNamed) {
        _breaks.add(next);
      }
      _known++;
    }
    return _known != before;
  }

  /// All of it, for as many [columns] as there is room for.
  List<PhotoLine> linesFor(int columns) => [
    for (final (index, part) in _breaks.indexed) ...[
      if (part.isNamed) DayLine(part.start, day: part.day),
      for (
        var start = part.start, end = _breaks.elementAtOrNull(index + 1)?.start ?? count;
        start < end;
        start += columns
      )
        PictureLine(start, count: (end - start).clamp(1, columns)),
    ],
  ];
}

extension on BaseItemDto {
  DateTime? get takenDay => switch (takenAt) {
    null => null,
    final time => DateTime(time.year, time.month, time.day),
  };
}

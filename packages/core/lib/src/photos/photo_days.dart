import 'dart:math';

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

/// What a picture stands below. Folders stand below nothing, and neither does anything in a list that goes by something
/// else than time.
typedef _Heading = ({DateTime? day, bool isNamed});

/// Puts the pictures of a list below the days they were taken on.
///
/// Where a day begins is only known once everything before it has been there. So this goes on from the start of the list
/// without a gap, and past what is known it has only some empty places, which have the list load what comes next. It keeps
/// the days, because the list lets go of pictures that are far away.
class PhotoDays {
  /// With what was known [before] the list was asked for anew. That holds for each picture until it has come again, so
  /// what someone looks at stays where it is.
  PhotoDays(this._items, {required bool hasDays, required int ahead, PhotoDays? before})
    : _hasDays = hasDays,
      _ahead = ahead,
      _headings = [...?before?._headings] {
    _old.addAll(Iterable.generate(known));
    read();
  }

  final PagedList<BaseItemDto> _items;

  /// Whether the list goes by time. In any other order the pictures follow each other without a word between them.
  final bool _hasDays;

  /// How many empty places there are at most.
  final int _ahead;

  /// Of each picture from the start on.
  final List<_Heading> _headings;

  /// The places whose pictures have not come again yet.
  final _old = <int>{};

  /// How many pictures from the start on were there.
  int get known => _headings.length;

  /// How many places there are, with the empty ones.
  int get count => (_items.total ?? 0).clamp(0, known + _ahead);

  /// Takes what has arrived since the last time. Returns whether that was anything new.
  bool read() {
    var isNew = false;
    if (_items.total case final int total when total < known) {
      _headings.length = total;
      isNew = true;
    }
    _old.removeWhere((place) {
      final item = _items[place];
      if (item != null) {
        final heading = _headingOf(item);
        isNew = isNew || heading != _headings[place];
        _headings[place] = heading;
      }
      return item != null || place >= known;
    });
    for (var item = _items[known]; item != null; item = _items[known]) {
      _headings.add(_headingOf(item));
      isNew = true;
    }
    return isNew;
  }

  _Heading _headingOf(BaseItemDto item) {
    final isNamed = _hasDays && !item.isPhotoFolder;
    return (day: isNamed ? item.takenDay : null, isNamed: isNamed);
  }

  /// All of it, for as many [columns] as there is room for.
  List<PhotoLine> linesFor(int columns) {
    final count = this.count;
    final lines = <PhotoLine>[];
    for (var start = 0, end = 0; start < count; start = end) {
      final heading = _headings.elementAtOrNull(start);
      // The empty places go on with the last day.
      while (end < count && (end >= known || _headings[end] == heading)) {
        end++;
      }
      if (heading case (:final day, isNamed: true)) {
        lines.add(DayLine(start, day: day));
      }
      for (var first = start; first < end; first += columns) {
        lines.add(PictureLine(first, count: min(columns, end - first)));
      }
    }
    return lines;
  }
}

extension on BaseItemDto {
  DateTime? get takenDay => switch (takenAt) {
    null => null,
    final time => DateTime(time.year, time.month, time.day),
  };
}

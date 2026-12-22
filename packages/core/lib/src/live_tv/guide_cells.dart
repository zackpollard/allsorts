import 'programme.dart';

/// One box in a row of the guide: a programme, or a time without one.
class GuideCell {
  const GuideCell({required this.start, required this.end, this.programme, this.isLoaded = true});

  final DateTime start;
  final DateTime end;

  /// Null where the guide has nothing to say.
  final Programme? programme;

  /// Whether the server has been asked about this time.
  final bool isLoaded;

  bool contains(DateTime time) => !start.isAfter(time) && end.isAfter(time);

  GuideCell _cut({DateTime? start, DateTime? end}) =>
      GuideCell(start: start ?? this.start, end: end ?? this.end, programme: programme, isLoaded: isLoaded);
}

/// Fills [start] to [end] without holes. Gaps are cut at every [step], so that a channel without a guide
/// can still be walked through.
///
/// Guides contain programmes that overlap. The later one wins, because it is what will be shown.
List<GuideCell> fillWithCells(
  Iterable<Programme> programmes, {
  required DateTime start,
  required DateTime end,
  required Duration step,
}) {
  final sorted = [...programmes]..sort((a, b) => a.start.compareTo(b.start));
  final cells = <GuideCell>[];
  var reached = start;
  for (final (index, programme) in sorted.indexed) {
    final next = sorted.elementAtOrNull(index + 1);
    final last = next != null && next.start.isBefore(programme.end) ? next.start : programme.end;
    if (!last.isAfter(programme.start) || !last.isAfter(reached)) {
      continue;
    }

    cells
      ..addAll(cutGap(reached, programme.start, step))
      ..add(GuideCell(start: programme.start, end: last, programme: programme));
    reached = last;
  }
  return cells..addAll(cutGap(reached, end, step));
}

/// The time from [start] to [end], cut wherever a [step] begins. The steps are the same for every channel.
List<GuideCell> cutGap(DateTime start, DateTime end, Duration step, {bool isLoaded = true}) {
  final cells = <GuideCell>[];
  for (var from = start; from.isBefore(end);) {
    final next = DateTime.fromMillisecondsSinceEpoch(
      (from.millisecondsSinceEpoch ~/ step.inMilliseconds + 1) * step.inMilliseconds,
      isUtc: true,
    );
    final to = next.isBefore(end) ? next : end;
    cells.add(GuideCell(start: from, end: to, isLoaded: isLoaded));
    from = to;
  }
  return cells;
}

/// Puts stretches of cells that follow each other together. A programme that runs across a border is in both.
List<GuideCell> joinCells(Iterable<List<GuideCell>> stretches) {
  final joined = <GuideCell>[];
  for (final cell in stretches.expand((stretch) => stretch)) {
    final programme = cell.programme;
    if (programme != null) {
      // A programme knows best where it starts, and only the later stretch knows what cuts it short.
      while (joined.isNotEmpty && joined.last.end.isAfter(cell.start)) {
        final last = joined.removeLast();
        if (last.programme?.id != programme.id && last.start.isBefore(cell.start)) {
          joined.add(last._cut(end: cell.start));
        }
      }
      joined.add(cell);
      continue;
    }

    final reached = joined.lastOrNull?.end;
    if (reached == null || !cell.start.isBefore(reached)) {
      joined.add(cell);
    } else if (cell.end.isAfter(reached)) {
      joined.add(cell._cut(start: reached));
    }
  }
  return joined;
}

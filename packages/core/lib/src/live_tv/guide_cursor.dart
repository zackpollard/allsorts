import 'dart:async';
import 'dart:math';

import '../constants.dart';
import '../observable.dart';
import 'guide.dart';
import 'guide_cells.dart';

/// Where someone is in the guide, and the stretch of time that is on screen.
class GuidePlace {
  const GuidePlace({required this.start, this.row = 0, this.time, this.isOnChannel = false});

  /// The channel, counted from the first.
  final int row;

  /// Kept while going up and down. Null for whatever is on now, also as time goes by.
  final DateTime? time;

  /// The time at the left edge of the screen.
  final DateTime start;

  /// On the channel itself, rather than on something it shows.
  final bool isOnChannel;

  GuidePlace copyWith({int? row, DateTime? Function()? time, DateTime? start, bool? isOnChannel}) => GuidePlace(
    row: row ?? this.row,
    time: time == null ? this.time : time(),
    start: start ?? this.start,
    isOnChannel: isOnChannel ?? this.isOnChannel,
  );
}

/// Moves around in the guide, one programme or channel at a time. Stays on its channel when others come or go.
class GuideCursor {
  GuideCursor({required Guide guide, required DateTime Function() now, this.span = guideSpan})
    : _guide = guide,
      _now = now {
    _stopGuide = _guide.channels.listen((_) => _listen());
    _listen();
  }

  final Guide _guide;
  final DateTime Function() _now;

  /// How much time fits on the screen.
  final Duration span;

  late final place = Observable(GuidePlace(start: earliest));

  late final void Function() _stopGuide;
  void Function()? _stopList;

  /// The channel to stay on. Null until it is known.
  String? _wanted;
  Future<bool>? _search;
  bool _isDisposed = false;

  /// Where the guide ends, as the server says. Null until that is known.
  DateTime? end;

  DateTime get _end => end ?? _now().add(guideReach);

  /// There is nothing before this that someone could still watch or record.
  DateTime get earliest => _floor(_now());

  /// Shows the end too, wherever between two marks that is.
  DateTime get _latestStart {
    final exact = _end.subtract(span);
    final floor = _floor(exact);
    final last = floor.isBefore(exact) ? floor.add(guideStep) : floor;
    return last.isBefore(earliest) ? earliest : last;
  }

  int get _total => _guide.channels.value.total ?? 0;

  String? get channelId => _guide.channels.value[place.value.row]?.id;

  DateTime get time => place.value.time ?? _now();

  /// What is under the highlight. Null until the channel is known.
  GuideCell? get cell => channelId == null ? null : _cellAt(channelId!, time);

  /// Looks at what surrounds [time] too, because only that tells where a programme is cut short.
  GuideCell _cellAt(String channelId, DateTime time) => _guide
      .cells(channelId, from: time.subtract(guideBlock), to: time.add(guideBlock))
      .firstWhere((cell) => cell.contains(time));

  /// The days there is a guide for, by the calendar of this device.
  List<DateTime> get days {
    final today = _now().toLocal();
    final last = _end.toLocal();
    final days = <DateTime>[];
    for (var i = 0; days.isEmpty || !days.last.isAfter(last); i++) {
      days.add(DateTime(today.year, today.month, today.day + i));
    }
    return days.length > 1 ? (days..removeLast()) : days;
  }

  void dispose() {
    _isDisposed = true;
    _stopGuide();
    _stopList?.call();
  }

  void _listen() {
    _stopList?.call();
    _stopList = _guide.channels.value.revision.listen((_) => _follow());
  }

  void _follow() {
    if (_total == 0) {
      return;
    }

    final hasMoved = channelId == null ? place.value.row >= _total : channelId != _wanted;
    if (_wanted case final String wanted when hasMoved) {
      unawaited(goToChannel(wanted));
      return;
    }

    _wanted ??= channelId;
  }

  /// Goes to a channel wherever it is in the list. Returns false when it is not there.
  Future<bool> goToChannel(String id) {
    _wanted = id;
    return _search ??= _find().whenComplete(() => _search = null);
  }

  Future<bool> _find() async {
    int? row;
    // Someone may move on while the list is still loading.
    for (String? found; found != _wanted;) {
      found = _wanted;
      row = found == null ? place.value.row : await _guide.indexOf(found);
    }
    if (!_isDisposed) {
      goToRow(row ?? place.value.row);
    }
    return row != null;
  }

  /// Returns false at the first and last channel.
  bool moveBy(int rows) => goToRow(place.value.row + rows);

  bool goToRow(int row) {
    final last = max(0, _total - 1);
    final next = row.clamp(0, last);
    final hasMoved = next != place.value.row;
    _wanted = _guide.channels.value[next]?.id;
    if (hasMoved) {
      place.value = place.value.copyWith(row: next);
    }
    return hasMoved;
  }

  /// To the programme before, or to the channel itself from the first one.
  void left() {
    final current = cell;
    if (place.value.isOnChannel) {
      return;
    }

    if (current == null || !current.start.isAfter(earliest)) {
      place.value = place.value.copyWith(isOnChannel: true);
      return;
    }

    final before = _cellAt(channelId!, current.start.subtract(const Duration(milliseconds: 1)));
    final start = before.start.isBefore(place.value.start) ? _floor(before.start) : place.value.start;
    _highlight(before, start: start);
  }

  void right() {
    if (place.value.isOnChannel) {
      place.value = place.value.copyWith(isOnChannel: false);
      return;
    }

    final current = cell;
    if (current == null || !current.end.isBefore(_end)) {
      return;
    }

    final after = _cellAt(channelId!, current.end);
    final isWhole = !after.end.isAfter(place.value.start.add(span));
    // Going on, what comes next matters more than what was.
    _highlight(after, start: isWhole ? place.value.start : _floor(after.start).subtract(guideStep));
  }

  void _highlight(GuideCell cell, {required DateTime start}) {
    final limited = _limit(start);
    final isNow = cell.contains(_now());
    place.value = place.value.copyWith(
      start: limited,
      time: () => isNow ? null : (cell.start.isBefore(limited) ? limited : cell.start),
    );
  }

  /// Keeps the time of day, also when the clocks change in between.
  void goToDay(DateTime day) {
    final shown = place.value.start.toLocal();
    final start = _limit(DateTime(day.year, day.month, day.day, shown.hour, shown.minute).toUtc());
    place.value = place.value.copyWith(start: start, time: () => start == earliest ? null : start, isOnChannel: false);
  }

  void goToNow() => place.value = GuidePlace(row: place.value.row, start: earliest);

  /// Lets go of what is over. Call it now and then.
  void tick() {
    final GuidePlace(:start, :time) = place.value;
    if (start.isBefore(earliest)) {
      place.value = place.value.copyWith(
        start: earliest,
        time: () => time == null || time.isBefore(earliest) ? null : time,
      );
    }
  }

  DateTime _limit(DateTime start) =>
      start.isBefore(earliest) ? earliest : (start.isAfter(_latestStart) ? _latestStart : start);

  static DateTime _floor(DateTime time) {
    final step = guideStep.inMilliseconds;
    return DateTime.fromMillisecondsSinceEpoch(time.millisecondsSinceEpoch ~/ step * step, isUtc: true);
  }
}

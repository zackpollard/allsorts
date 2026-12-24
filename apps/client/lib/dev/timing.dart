import 'dart:async';
import 'dart:developer';
import 'dart:math';
import 'dart:ui';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

/// What someone waits for after a press, or while the app opens.
enum Moment {
  /// The device has said what it is.
  platform,

  /// A page came or went.
  page(isDrawn: true),

  /// What a page asked for has come.
  content(isDrawn: true),

  /// Cards that were not there before, or the programmes of the guide.
  cards(isDrawn: true),

  /// The server has said how to play it, so it goes to the player.
  answered,

  /// The player is ready to begin.
  opened,

  /// The clock of the player runs, and with it the picture.
  moving;

  const Moment({this.isDrawn = false});

  /// Whether it only counts once it is on the screen.
  final bool isDrawn;
}

/// What is timed now. Only development builds ever begin one, so in all others the marks below do nothing.
Run? _run;

/// What was on screen before, because drawing that again is no news.
final _seen = Expando<bool>();

/// From here on, everything that happens belongs to a new press.
Run beginRun() => _run = Run();

void mark(Moment moment) => _run?.note(moment);

/// For every row and grid that has its [cards]. The same ones count once.
void markCards(Object cards) {
  if (_run != null && _seen[cards] == null) {
    _seen[cards] = true;
    mark(Moment.cards);
  }
}

/// For every picture, each time it is built. It is there as well when it turns out that there is none.
void markPicture(BuildContext place, {required bool isThere}) {
  if (_run != null && _seen[place] != isThere) {
    _seen[place] = isThere;
    _run!.notePicture(place, isThere: isThere);
  }
}

/// Players say where they are only when asked, and the app asks twice a second. For this the player is asked more often,
/// from when it was told to play until its picture moves.
Future<void> markMoving(Future<Duration> Function() getPosition) async {
  final run = _run;
  if (run == null || run.has(Moment.moving)) {
    return;
  }

  try {
    final beginning = await getPosition();
    while (run == _run && !run.isOver) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (await getPosition() != beginning) {
        return run.note(Moment.moving);
      }
    }
  } on PlayerException {
    // Closed before it moved.
  }
}

/// Counts what is asked of the server.
class TimedTransport implements ApiTransport {
  const TimedTransport(this._inner);

  final ApiTransport _inner;

  @override
  Future<ApiResponse> send(ApiRequest request) async {
    final answer = _run?.noteQuestion();
    try {
      return await _inner.send(request);
    } finally {
      answer?.call();
    }
  }
}

/// Sees every page come and go.
class PageObserver extends NavigatorObserver {
  @override
  void didChangeTop(Route<Object?> top, Route<Object?>? previous) => mark(Moment.page);
}

/// One press, or the start of the app, with everything that came of it. All times are on the clock that
/// [FrameTiming] and [Timeline] share, in microseconds.
class Run {
  Run({int? start}) : start = start ?? Timeline.now;

  static const _step = Duration(milliseconds: 100);

  /// Longer than any delay of the screens, and than the second a release build takes to tell of its frames.
  static const _rest = Duration(milliseconds: 1400);
  static const _limit = Duration(seconds: 20);
  static const _screenBeat = Duration.microsecondsPerSecond / 60;

  /// While something moves, the next frame begins sooner after the last one than this.
  static const _stillAfter = 2 * _screenBeat;

  final int start;
  final _moments = <Moment, int>{};

  /// By where they are. Null until they have come.
  final _pictures = <BuildContext, int?>{};
  final _questions = <({int from, int? to})>[];
  int _news = 0;

  /// Whether nobody waits for more.
  bool get isOver => _isOver;
  bool _isOver = false;

  bool has(Moment moment) => _moments.containsKey(moment);

  void note(Moment moment, {int? at}) {
    _news++;
    _moments.putIfAbsent(moment, () => at ?? Timeline.now);
  }

  void notePicture(BuildContext place, {required bool isThere, int? at}) {
    if (!_isOver) {
      _news++;
      _pictures[place] = isThere ? at ?? Timeline.now : null;
    }
  }

  /// Returns what to call when the answer is there.
  void Function({int? at}) noteQuestion({int? at}) {
    final (index, from) = (_questions.length, at ?? Timeline.now);
    _news++;
    _questions.add((from: from, to: null));
    return ({int? at}) {
      _news++;
      _questions[index] = (from: from, to: at ?? Timeline.now);
    };
  }

  /// Waits until everything has come and nothing new follows. Returns false when that takes too long.
  Future<bool> settle() async {
    var (rested, news) = (Duration.zero, _news);
    for (var waited = Duration.zero; waited < _limit && rested < _rest && this == _run; waited += _step) {
      await Future<void>.delayed(_step);
      rested = _isBusy || news != _news ? Duration.zero : rested + _step;
      news = _news;
    }
    return rested >= _rest;
  }

  bool get _isBusy =>
      _questions.any((question) => question.to == null) ||
      (has(Moment.answered) && !has(Moment.moving)) ||
      // Some are only shown once they are loaded.
      PaintingBinding.instance.imageCache.pendingImageCount > 0 ||
      _awaited > 0;

  int get _awaited => _pictures.entries.where((picture) => picture.value == null && _isInView(picture.key)).length;

  static bool _isInView(BuildContext place) {
    final box = place.mounted ? place.findRenderObject() : null;
    if (box is! RenderBox || !box.hasSize) {
      return false;
    }

    final view = View.of(place);
    final area = MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
    return area.overlaps(Offset.zero & view.physicalSize / view.devicePixelRatio);
  }

  /// Everything in milliseconds since [from], or the press. Gives back what was on screen.
  Map<String, Object> close(List<FrameTiming> frames, {int? from}) {
    final own = [...frames.where((frame) => frame.at(FramePhase.buildStart) >= start)];
    double ms(int time) => _round(time - (from ?? start));

    /// The first frame that can show what happened at [time].
    double? drawn(int time) => switch (own.where((frame) => frame.at(FramePhase.buildFinish) >= time).firstOrNull) {
      final FrameTiming frame => ms(frame.at(FramePhase.rasterFinish)),
      null => null,
    };

    final arrived = [
      for (final MapEntry(key: place, value: time) in _pictures.entries)
        if (time != null && _isInView(place)) time,
    ];
    final waiting = _awaited;
    _isOver = true;
    _pictures.clear();
    return {
      'first': ?drawn(start),
      for (final MapEntry(key: moment, value: time) in _moments.entries)
        moment.name: ?(moment.isDrawn ? drawn(time) : ms(time)),
      if (arrived.isNotEmpty) 'picture': ?drawn(arrived.reduce(max)),
      if (waiting > 0) 'missing': waiting,
      'frames': _countMovement(own),
      'missed': _countMissed(own),
      if (own.isNotEmpty) 'slowest': _round(own.map((frame) => frame.totalSpan.inMicroseconds).reduce(max)),
      'questions': _questions.length,
      'inTurn': _countInTurn(),
    };
  }

  static bool _isStill(FrameTiming last, FrameTiming next) =>
      next.at(FramePhase.vsyncStart) - last.at(FramePhase.rasterFinish) > _stillAfter;

  /// How many frames it took until the screen came to rest for the first time.
  static int _countMovement(List<FrameTiming> frames) {
    final rest = [for (var i = 1; i < frames.length; i++) i].where((i) => _isStill(frames[i - 1], frames[i]));
    return rest.firstOrNull ?? frames.length;
  }

  /// How often the screen had to show the same frame again while something moved.
  static int _countMissed(List<FrameTiming> frames) {
    var missed = 0;
    for (var i = 1; i < frames.length; i++) {
      final (last, next) = (frames[i - 1], frames[i]);
      final beats = (next.at(FramePhase.vsyncStart) - last.at(FramePhase.vsyncStart)) / _screenBeat;
      missed += _isStill(last, next) ? 0 : max(0, beats.round() - 1);
    }
    return missed;
  }

  /// How many questions had to wait for the answer to another, which costs a way to the server and back each time.
  int _countInTurn() {
    final answered = [
      for (final (:from, :to) in _questions)
        if (to != null) (from: from, to: to),
    ]..sort((a, b) => a.to.compareTo(b.to));
    var (count, free) = (0, start);
    for (final (:from, :to) in answered) {
      if (from >= free) {
        count++;
        free = to;
      }
    }
    return count;
  }

  static double _round(int microseconds) => (microseconds / 100).round() / 10;
}

/// How evenly the screen moved, in milliseconds. The number after each name is how many of a hundred frames were no slower.
Map<String, Object> summarizeFrames(List<FrameTiming> frames) {
  const rest = 500;
  double ms(Duration duration) => duration.inMicroseconds / 1000;
  String at(List<double> sorted, double q) => sorted[((sorted.length - 1) * q).round()].toStringAsFixed(1);
  final starts = [for (final frame in frames) frame.at(FramePhase.vsyncStart) / 1000];
  final gaps = [for (var i = 1; i < starts.length; i++) starts[i] - starts[i - 1]].where((gap) => gap < rest).toList()
    ..sort();
  if (gaps.isEmpty) {
    return {'frames': frames.length};
  }

  final build = [for (final frame in frames) ms(frame.buildDuration)]..sort();
  final raster = [for (final frame in frames) ms(frame.rasterDuration)]..sort();
  return {
    'frames': frames.length,
    'gap50': at(gaps, .5),
    'gap95': at(gaps, .95),
    'gap99': at(gaps, .99),
    'build95': at(build, .95),
    'raster95': at(raster, .95),
    // Beyond three frames the screen was at rest between two movements.
    'dropped': gaps.where((gap) => gap > gaps.first * 1.5 && gap < gaps.first * 3.5).length,
  };
}

extension on FrameTiming {
  int at(FramePhase phase) => timestampInMicroseconds(phase);
}

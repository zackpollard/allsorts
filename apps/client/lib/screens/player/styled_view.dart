import 'dart:async';
import 'dart:ui' as ui;

import 'package:core/core.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../picture_area.dart';
import '../../scope.dart';
import 'styled_letters.dart';
import 'styled_sheet.dart';

/// Draws subtitles in ASS and SSA the way their makers meant them.
class StyledView extends StatefulWidget {
  const StyledView({
    super.key,
    required this.subtitles,
    required this.clock,
    this.offset = Duration.zero,
    required this.source,
    this.shape = PictureShape.fit,
    this.insets = EdgeInsets.zero,
  });

  final StyledSubtitles subtitles;

  final PositionClock clock;

  /// How much later in the file than in the video everything is taken from.
  final Duration offset;

  /// The video they belong to.
  final MediaSourceInfo? source;
  final PictureShape shape;

  /// Room taken by whatever else is at the bottom, and by a menu at the side.
  final EdgeInsets insets;

  @override
  State<StyledView> createState() => _StyledViewState();
}

class _StyledViewState extends State<StyledView> {
  /// A new picture for each one of a film would be more than a TV can do beside everything else.
  static const _step = Duration(milliseconds: 33);
  static const _longestStep = Duration(milliseconds: 250);

  /// Above this, movement is no longer movement, and less has to be drawn.
  static const _mostEffort = Duration(milliseconds: 100);

  /// Timers that are late make up for it by looking again.
  static const _longestRest = Duration(seconds: 5);

  StyledScribe? _scribe;
  late StyledSheet _sheet;
  late FontBook _fonts;
  late StyledStage _stage;
  late List<void Function()> _stops;
  Timer? _turn;
  bool _isMoving = false;

  /// How long it takes to draw while something moves. The rest of the app has to get its turn as well.
  Duration _effort = Duration.zero;

  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addTimingsCallback(_learn);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final known = _scribe;
    final around = DefaultTextStyle.of(context).style;
    if (known?.around == around) {
      return;
    }

    _scribe = StyledScribe(around);
    if (known != null) {
      _end();
    }
    _begin();
  }

  @override
  void didUpdateWidget(StyledView old) {
    super.didUpdateWidget(old);
    if (old.subtitles != widget.subtitles) {
      _end();
      _begin();
    } else {
      _follow();
    }
  }

  @override
  void dispose() {
    SchedulerBinding.instance.removeTimingsCallback(_learn);
    _end();
    super.dispose();
  }

  void _begin() {
    final scribe = _scribe!;
    final faces = widget.subtitles.fonts.value;
    _fonts = FontBook()..add(faces.where(StyledFonts.shared.has).toList());
    _stage = StyledStage(widget.subtitles.file, fonts: _fonts, measure: scribe.measure, video: widget.subtitles.video);
    _sheet = StyledSheet(_stage, scribe);
    _stops = [
      widget.subtitles.fonts.listen((faces) => unawaited(_takeFonts(faces))),
      widget.subtitles.arrivals.listen((_) => _follow()),
    ];
    // Where the same lines come from elsewhere, nobody should see the change.
    if (faces.every(StyledFonts.shared.has)) {
      _follow();
    }
    unawaited(_takeFonts(faces));
  }

  void _end() {
    _turn?.cancel();
    for (final stop in _stops) {
      stop();
    }
    _sheet.dispose();
  }

  Future<void> _takeFonts(List<FontFace> faces) async {
    final stage = _stage;
    final logger = ServicesScope.of(context).logger;
    final known = [
      for (final face in faces)
        if (await StyledFonts.shared.add(face, logger: logger)) face,
    ];
    if (mounted && stage == _stage) {
      _fonts.add(known);
      _stage.setAgain();
      _follow();
    }
  }

  void _learn(List<ui.FrameTiming> timings) {
    if (!_isMoving) {
      return;
    }

    _effort = timings.last.buildDuration + timings.last.rasterDuration;
    // The engine tells about its pictures once a second. Until then, those with less in them would come as rarely.
    if (_effort > _mostEffort && _stage.easeOff()) {
      _effort = Duration.zero;
    }
  }

  /// Shows what belongs to this moment, and comes back when there is something else to see.
  void _follow() {
    _turn?.cancel();
    final moment = (widget.clock.position + widget.offset).inMilliseconds;
    _sheet.show(_stage.at(moment));
    _isMoving = _stage.isMovingAt(moment);
    if (!_isMoving) {
      _stage.recover();
    }
    if (widget.clock.pace <= 0) {
      return;
    }

    final next = _stage.changeAfter(moment);
    if (_isMoving) {
      final step = _effort * 2;
      _turn = Timer(step < _step ? _step : (step > _longestStep ? _longestStep : step), _follow);
    } else if (next != null) {
      final rest = Duration(microseconds: ((next - moment) * 1000 / widget.clock.pace).round());
      _turn = Timer(rest > _longestRest ? _longestRest : rest, _follow);
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final screen = constraints.biggest;
      return RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: _StyledPainter(
            _sheet,
            video: _findVideo(screen),
            free: findFreeArea(screen, insets: widget.insets, shape: widget.shape),
            pixelRatio: MediaQuery.devicePixelRatioOf(context),
          ),
        ),
      );
    },
  );

  /// The canvas of a file lies exactly over the video.
  Rect _findVideo(Size screen) {
    final StyledCanvas(:width, :height) = _stage.canvas;
    final video = switch (widget.subtitles.video) {
      (:final width, :final height) => Size(width.toDouble(), height.toDouble()),
      null => Size(width, height),
    };
    return pictureArea(
      picture: displaySize(video, aspectRatio: widget.source?.aspectRatio),
      screen: screen,
      shape: widget.shape,
    );
  }
}

class _StyledPainter extends CustomPainter {
  _StyledPainter(this._sheet, {required this.video, required this.free, required this.pixelRatio})
    : super(repaint: _sheet);

  final StyledSheet _sheet;
  final Rect video;
  final Rect free;
  final double pixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    _sheet.paint(canvas, video: video, free: free, pixelRatio: pixelRatio);
  }

  @override
  bool shouldRepaint(_StyledPainter old) =>
      old._sheet != _sheet || old.video != video || old.free != free || old.pixelRatio != pixelRatio;
}

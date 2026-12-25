import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../components/line_mouse.dart';
import '../../components/observe.dart';
import '../../components/pressable.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'seek_bubble.dart';
import 'seek_preview.dart';
import 'video_stage.dart';

/// Where the video is. With focus on it, the remote moves the mark along it.
///
/// Of a video that is still being made it shows how much there is so far, within the length it will have.
class Timeline extends StatefulWidget {
  const Timeline({
    super.key,
    required this.player,
    required this.scrubber,
    required this.focusNode,
    this.programme,
    this.form = ControlsForm.bar,
  });

  final QueuePlayer player;
  final Scrubber scrubber;
  final FocusNode focusNode;

  /// The one on screen on a channel. The line then goes by the clock, from its beginning to its end.
  final ProgrammeTimes? programme;

  /// Of the controls it is one of. Under a finger it is larger while that holds it, and says where one was before.
  final ControlsForm form;

  @override
  State<Timeline> createState() => _TimelineState();
}

class _TimelineState extends State<Timeline> {
  /// So near to where one was, in the reach of a hand, that a finger means to leave everything as it is.
  static const _backReach = 2.5;

  /// Across the room the line is only for where someone is.
  late final bool _isNear = ServicesScope.of(context).platform.isNear;
  bool _hasFocus = false;

  /// The line is for this one. While a hand holds the mark it stays, however far that goes.
  late ProgrammeTimes? _programme = widget.programme;

  /// Whether a hand holds the line, and has come back to where the video is.
  bool _isHeld = false;
  bool _isBack = false;

  bool get _isForFingers => widget.form != ControlsForm.bar;

  Playback get _playback => widget.player.playback;

  Scrubber get _scrubber => widget.scrubber;

  @override
  void didUpdateWidget(Timeline old) {
    super.didUpdateWidget(old);
    if (!_scrubber.isHeld) {
      _programme = widget.programme;
    }
  }

  void _hold(TimelineSpan span, LineSpot spot) {
    final wasAway = _isHeld && !_isBack;
    final aim = _aim(span, spot);
    if (_isBack && wasAway) {
      unawaited(HapticFeedback.selectionClick());
    }
    _isHeld = true;
    _scrubber.hold(aim);
  }

  void _cancel() {
    _isHeld = false;
    _scrubber.cancel();
  }

  void _drop() {
    _isHeld = false;
    _isBack ? _scrubber.cancel() : _scrubber.confirm();
    if (!_isNear) {
      widget.focusNode.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = _playback.state.value;
    return RemoteArea(
      focusNode: widget.focusNode,
      // The screen decides what a press means, because it depends on what else is shown.
      onPress: (_) => false,
      onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
      child: ObserveAll(
        [_playback.position, _playback.reach, _scrubber.target, widget.player.chapters, widget.player.parts],
        builder: (context) {
          final now = SessionScope.of(context).liveTv.now();
          final target = _scrubber.target.value;
          final programme = _programme;
          final style = TextStyles.label.copyWith(
            fontSize: _isForFingers ? 15 : null,
            fontFeatures: const [FontFeature.tabularFigures()],
          );
          // The words beside the line would push it about under a finger, which has them above it.
          final told = _isForFingers && _scrubber.isHeld ? null : target;
          final (:text, :isLive) = _describeRest(told);
          final span = TimelineSpan.of(_playback, now: now, programme: programme);
          final track = TimelineTrack(
            span: span,
            position: _playback.position.value,
            reach: _playback.isComingIn ? _playback.reach.value : null,
            target: target,
            chapters: widget.player.chapters.value,
            parts: _isNear ? widget.player.parts.value : const [],
            hasFocus: _hasFocus,
            isForFingers: _isForFingers,
            bubble: target == null || !_hasBubble ? null : _buildBubble(target, isLive: _scrubber.isAtLive),
          );
          final line = Row(
            spacing: _isForFingers ? 14 : 18,
            children: [
              if (!_isForFingers) _PlaySign(player: widget.player),
              ConstrainedBox(
                constraints: _widthOf(_isForFingers ? 0 : 74),
                child: Text(
                  programme == null ? formatClock(told ?? _playback.position.value) : formatTime(programme.start),
                  style: style,
                  // "10:00 am" is a little too wide for that, and may reach into the gap beside it.
                  softWrap: false,
                  overflow: TextOverflow.visible,
                ),
              ),
              Expanded(
                // Every place on a line without a length would be the beginning.
                child: span.length <= Duration.zero
                    ? track
                    : LineMouse(
                        // What someone takes hold of in one video is no place in the next.
                        key: ValueKey(state.item?.id),
                        describe: (context, spot) {
                          final (:place, :isLive) = _aim(span, spot);
                          return (
                            share: span.shareOf(place),
                            // Words alone stay by the pointer at the ends of the line.
                            child: ConstrainedBox(
                              constraints: BoxConstraints(maxWidth: _bubbleWidth),
                              child: _buildBubble(place, isLive: isLive, rest: previewDelay),
                            ),
                          );
                        },
                        onHold: (spot) => _hold(span, spot),
                        onDrop: _drop,
                        onCancel: _cancel,
                        child: track,
                      ),
              ),
              ConstrainedBox(
                constraints: _widthOf(_isForFingers ? 0 : 82),
                child: Text(
                  text,
                  style: isLive ? style.copyWith(color: Palette.accent) : style,
                  textAlign: TextAlign.right,
                ),
              ),
              if (_isNear && !_isForFingers && _playback.isComingIn) _LiveSign(player: widget.player),
            ],
          );
          return _isForFingers ? _describe(line) : line;
        },
      ),
    );
  }

  /// Someone who cannot see the line goes along it in steps.
  Widget _describe(Widget line) {
    final place = _scrubber.target.value ?? _playback.position.value;
    final profile = SessionScope.of(context).profile;
    String describe(Duration place, {bool isLive = false}) => describePlace(
      context,
      widget.player,
      place.isNegative ? Duration.zero : place,
      isLive: isLive,
      programme: _programme,
    );
    return Semantics(
      container: true,
      slider: true,
      label: t('place_in_video'),
      value: describe(place, isLive: _scrubber.target.value == null ? _playback.isAtLive : _scrubber.isAtLive),
      increasedValue: describe(place + profile.skipForwardLength),
      decreasedValue: describe(place - profile.skipBackLength),
      onIncrease: () => _scrubber.move(1),
      onDecrease: () => _scrubber.move(-1),
      excludeSemantics: true,
      child: line,
    );
  }

  /// The hand on the line brings its own. Under a finger there is only one while something is held, such as the picture,
  /// and where the controls are below that it is there.
  bool get _hasBubble => switch (widget.form) {
    ControlsForm.bar => !_scrubber.isHeld,
    ControlsForm.over => _scrubber.isHeld && !_isHeld,
    ControlsForm.below => false,
  };

  double get _bubbleWidth => _isForFingers ? SeekBubble.width : SeekPreviewImage.usualWidth;

  Aim _aim(TimelineSpan span, LineSpot spot) {
    final was = _playback.position.value;
    _isBack = _isForFingers && (spot.share - span.shareOf(was)).abs() < spot.reach * _backReach;
    return _isBack
        ? (place: was, isLive: _playback.isAtLive)
        : _scrubber.aim(span.placeAt(spot.share), reach: span.length * spot.reach);
  }

  /// The room for a time. "10:00 pm" needs more of it, which the line can give at a desk.
  BoxConstraints _widthOf(double width) =>
      _isNear ? BoxConstraints(minWidth: width) : BoxConstraints.tightFor(width: width);

  Widget _buildBubble(Duration place, {required bool isLive, Duration rest = Duration.zero}) => SeekBubble(
    player: widget.player,
    place: place,
    isLive: isLive,
    programme: _programme,
    rest: rest,
    isForFingers: _isForFingers,
  );

  /// How much is left, or how far behind the broadcast it is. On a channel that is at live, when the programme ends.
  ({String text, bool isLive}) _describeRest(Duration? target) {
    final shown = target ?? _playback.position.value;
    final isLive = target == null ? _playback.isAtLive : _scrubber.isAtLive;
    if (_playback.isComingIn && isLive) {
      return switch (_programme) {
        final ProgrammeTimes programme => (text: formatTime(programme.end), isLive: false),
        // The sign for it says so.
        null when _isNear => (text: '', isLive: true),
        null => (text: t('live'), isLive: true),
      };
    }

    final state = _playback.state.value;
    final end = state.isGrowing ? _playback.reach.value : state.duration;
    final left = end - shown;
    return (text: end == Duration.zero ? '' : '-${formatClock(left.isNegative ? Duration.zero : left)}', isLive: false);
  }
}

/// Whether it plays. At a desk this is a button, which shows what it does instead.
class _PlaySign extends StatelessWidget {
  const _PlaySign({required this.player});

  final QueuePlayer player;

  @override
  Widget build(BuildContext context) {
    final isPaused = player.playback.state.value.phase == PlaybackPhase.paused;
    final isButton = ServicesScope.of(context).platform.isNear;
    final sign = Icon(isPaused == isButton ? AppIcons.play : AppIcons.pause, size: 26, color: Palette.text);
    if (!isButton) {
      return sign;
    }

    return Semantics(
      container: true,
      button: true,
      label: t(isPaused ? 'play' : 'pause'),
      child: Pressable(onPress: () => unawaited(player.togglePause()), child: sign),
    );
  }
}

/// The way to what is broadcast now, at the end of the line. Lit while that is on the screen.
class _LiveSign extends StatelessWidget {
  const _LiveSign({required this.player});

  static const _dot = 8.0;

  final QueuePlayer player;

  @override
  Widget build(BuildContext context) {
    final isBehind = player.playback.isBehind;
    final color = isBehind ? Palette.textMuted : Palette.accent;
    return Semantics(
      container: true,
      button: true,
      label: t('go_to_live'),
      child: Pressable(
        onPress: isBehind ? () => unawaited(player.catchUp()) : null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 7,
          children: [
            SizedBox.square(
              dimension: _dot,
              child: DecoratedBox(
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
            ),
            ExcludeSemantics(
              child: Text(t('live'), style: TextStyles.label.copyWith(color: color)),
            ),
          ],
        ),
      ),
    );
  }
}

/// The line itself, for whatever plays.
class TimelineTrack extends StatelessWidget {
  const TimelineTrack({
    super.key,
    required this.span,
    required this.position,
    required this.hasFocus,
    this.reach,
    this.target,
    this.chapters = const [],
    this.parts = const [],
    this.bubble,
    this.isForFingers = false,
  });

  static const _height = 26.0;

  final TimelineSpan span;
  final Duration position;

  /// How much there is so far. Null when all of it is there.
  final Duration? reach;

  /// Where the mark is while it is being moved.
  final Duration? target;
  final List<Chapter> chapters;

  /// Stand out, so that they can be hit.
  final List<Segment> parts;
  final bool hasFocus;

  /// What stands above the mark while it is being moved.
  final Widget? bubble;

  /// Whether there is always something to take hold of. Then it also shows where live is, and where the video was before
  /// the mark was moved.
  final bool isForFingers;

  double get _bubbleWidth => isForFingers ? SeekBubble.width : SeekPreviewImage.usualWidth;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: _height,
    child: LayoutBuilder(
      builder: (context, constraints) => Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _TrackPainter(
                first: span.shareOf(Duration.zero),
                last: reach == null ? 1 : span.shareOf(reach!),
                progress: span.shareOf(position),
                mark: span.shareOf(target ?? position),
                cuts: [
                  for (final chapter in chapters)
                    if (chapter.start > Duration.zero) span.shareOf(chapter.start),
                ],
                parts: [for (final Segment(:start, :end) in parts) (from: span.shareOf(start), to: span.shareOf(end))],
                hasFocus: hasFocus || target != null,
                isForFingers: isForFingers,
                live: isForFingers && reach != null ? span.shareOf(reach!) : null,
                was: isForFingers && target != null ? span.shareOf(position) : null,
              ),
            ),
          ),
          if (bubble case final Widget bubble)
            Positioned(
              bottom: _height + 10,
              left: _placeBubble(span.shareOf(target ?? position) * constraints.maxWidth, constraints.maxWidth),
              width: _bubbleWidth,
              child: bubble,
            ),
        ],
      ),
    ),
  );

  /// Above the mark, but never past the ends of the line.
  double _placeBubble(double mark, double width) => (mark - _bubbleWidth / 2).clamp(0, max(0, width - _bubbleWidth));
}

class _TrackPainter extends CustomPainter {
  const _TrackPainter({
    required this.first,
    required this.last,
    required this.progress,
    required this.mark,
    required this.cuts,
    required this.parts,
    required this.hasFocus,
    required this.isForFingers,
    required this.live,
    required this.was,
  });

  static const _cutWidth = 3.0;
  static const _liveMark = Size(4, 17);
  static const _wasMark = Size(2, 17);

  /// Between these there is something to watch.
  final double first;
  final double last;

  final double progress;
  final double mark;

  /// Where chapters begin.
  final List<double> cuts;
  final List<({double from, double to})> parts;
  final bool hasFocus;
  final bool isForFingers;

  /// Where live is, and where the video was before the mark was moved. Null where nobody has to know.
  final double? live;
  final double? was;

  double get _thickness => switch (hasFocus) {
    true => 9,
    false => isForFingers ? 5 : 7,
  };

  /// Of the mark. Null while there is nobody to see it.
  double? get _radius => switch (hasFocus) {
    true => isForFingers ? 13 : 11,
    false => isForFingers ? 8 : null,
  };

  @override
  void paint(Canvas canvas, Size size) {
    final thickness = _thickness;
    final middle = size.height / 2;
    final line = Rect.fromLTWH(0, middle - thickness / 2, size.width, thickness);
    Rect between(double from, double to) =>
        Rect.fromLTRB(size.width * from, line.top, size.width * max(from, to), line.bottom);

    canvas
      ..save()
      ..clipRRect(RRect.fromRectAndRadius(line, Radius.circular(thickness / 2)));
    for (final cut in cuts) {
      final x = size.width * cut;
      canvas.clipRect(Rect.fromLTWH(x - _cutWidth / 2, line.top, _cutWidth, thickness), clipOp: ui.ClipOp.difference);
    }
    canvas
      ..drawRect(line, Paint()..color = const Color(0x33FFFFFF))
      ..drawRect(between(first, last), Paint()..color = const Color(0x4DFFFFFF))
      ..drawRect(between(first, max(progress, mark)), Paint()..color = Palette.accent.withValues(alpha: 0.45))
      ..drawRect(between(first, min(progress, mark)), Paint()..color = Palette.accent);
    for (final (:from, :to) in parts) {
      canvas.drawRect(between(from, to), Paint()..color = const Color(0x66FFFFFF));
    }
    canvas.restore();
    void drawMark(double at, Size size, Color color) => canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(line.width * at, middle), width: size.width, height: size.height),
        const Radius.circular(1),
      ),
      Paint()..color = color,
    );
    if (live case final double live) {
      drawMark(live, _liveMark, Palette.recording);
    }
    if (was case final double was) {
      drawMark(was, _wasMark, Palette.focus);
    }
    if (_radius case final double radius) {
      canvas.drawCircle(Offset(size.width * mark, middle), radius, Paint()..color = Palette.focus);
    }
  }

  @override
  bool shouldRepaint(_TrackPainter old) =>
      old.first != first ||
      old.last != last ||
      old.progress != progress ||
      old.mark != mark ||
      old.hasFocus != hasFocus ||
      old.isForFingers != isForFingers ||
      old.live != live ||
      old.was != was ||
      old.cuts.length != cuts.length ||
      !listEquals(old.parts, parts);
}

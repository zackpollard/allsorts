import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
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
import 'seek_preview.dart';

/// Where the video is. With focus on it, the remote moves the mark along it.
///
/// Of a video that is still being made it shows how much there is so far, within the length it will have.
class Timeline extends StatefulWidget {
  const Timeline({super.key, required this.player, required this.scrubber, required this.focusNode, this.programme});

  final QueuePlayer player;
  final Scrubber scrubber;
  final FocusNode focusNode;

  /// The one on screen on a channel. The line then goes by the clock, from its beginning to its end.
  final ProgrammeTimes? programme;

  @override
  State<Timeline> createState() => _TimelineState();
}

class _TimelineState extends State<Timeline> {
  /// Across the room the line is only for where someone is.
  late final bool _isAtDesk = ServicesScope.of(context).platform.isAtDesk;
  bool _hasFocus = false;

  /// The line is for this one. While a hand holds the mark it stays, however far that goes.
  late ProgrammeTimes? _programme = widget.programme;

  Playback get _playback => widget.player.playback;

  Scrubber get _scrubber => widget.scrubber;

  @override
  void didUpdateWidget(Timeline old) {
    super.didUpdateWidget(old);
    if (!_scrubber.isHeld) {
      _programme = widget.programme;
    }
  }

  void _drop() {
    _scrubber.confirm();
    if (!_isAtDesk) {
      widget.focusNode.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = _playback.state.value;
    final previews = state.item == null || state.source == null
        ? null
        : SeekPreviews.of(state.item!, state.source!, maxWidth: _previewPixels(context));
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
          final style = TextStyles.label.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
          final (:text, :isLive) = _describeRest(target);
          final span = TimelineSpan.of(_playback, now: now, programme: programme);
          final track = TimelineTrack(
            span: span,
            position: _playback.position.value,
            reach: _playback.isComingIn ? _playback.reach.value : null,
            target: target,
            chapters: widget.player.chapters.value,
            parts: _isAtDesk ? widget.player.parts.value : const [],
            hasFocus: _hasFocus,
            bubble: target == null || _scrubber.isHeld
                ? null
                : _buildBubble(target, now, previews, isLive: _scrubber.isAtLive),
          );
          Aim aim(LineSpot spot) => _scrubber.aim(span.placeAt(spot.share), reach: span.length * spot.reach);
          return Row(
            spacing: 18,
            children: [
              _PlaySign(player: widget.player),
              ConstrainedBox(
                constraints: _widthOf(74),
                child: Text(
                  programme == null ? formatClock(target ?? _playback.position.value) : formatTime(programme.start),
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
                          final (:place, :isLive) = aim(spot);
                          return (
                            share: span.shareOf(place),
                            // Words alone stay by the pointer at the ends of the line.
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: SeekPreviewImage.width),
                              child: _buildBubble(place, now, previews, isLive: isLive, rest: previewDelay),
                            ),
                          );
                        },
                        onHold: (spot) => _scrubber.hold(aim(spot)),
                        onDrop: _drop,
                        onCancel: _scrubber.cancel,
                        child: track,
                      ),
              ),
              ConstrainedBox(
                constraints: _widthOf(82),
                child: Text(
                  text,
                  style: isLive ? style.copyWith(color: Palette.accent) : style,
                  textAlign: TextAlign.right,
                ),
              ),
              if (_isAtDesk && _playback.isComingIn) _LiveSign(player: widget.player),
            ],
          );
        },
      ),
    );
  }

  /// The room for a time. "10:00 pm" needs more of it, which the line can give at a desk.
  BoxConstraints _widthOf(double width) =>
      _isAtDesk ? BoxConstraints(minWidth: width) : BoxConstraints.tightFor(width: width);

  Widget _buildBubble(
    Duration place,
    DateTime now,
    SeekPreviews? previews, {
    required bool isLive,
    Duration rest = Duration.zero,
  }) => _Bubble(
    text: _describePlace(place, now, isLive: isLive),
    picture: previews == null
        ? _pictureOf(_chapterAt(place))
        : SeekPreviewImage(previews: previews, position: place, rest: rest),
  );

  /// How much is left, or how far behind the broadcast it is. On a channel that is at live, when the programme ends.
  ({String text, bool isLive}) _describeRest(Duration? target) {
    final shown = target ?? _playback.position.value;
    final isLive = target == null ? _playback.isAtLive : _scrubber.isAtLive;
    if (_playback.isComingIn && isLive) {
      return switch (_programme) {
        final ProgrammeTimes programme => (text: formatTime(programme.end), isLive: false),
        // The sign for it says so.
        null when _isAtDesk => (text: '', isLive: true),
        null => (text: t('live'), isLive: true),
      };
    }

    final state = _playback.state.value;
    final end = state.isGrowing ? _playback.reach.value : state.duration;
    final left = end - shown;
    return (text: end == Duration.zero ? '' : '-${formatClock(left.isNegative ? Duration.zero : left)}', isLive: false);
  }

  String _describePlace(Duration place, DateTime now, {required bool isLive}) {
    if (isLive) {
      return t('live');
    }

    return [
      _programme == null ? formatClock(place) : formatTime(now.subtract(_playback.reach.value - place)),
      ?_partAt(place) ?? _chapterAt(place)?.name,
    ].join('   ');
  }

  String? _partAt(Duration place) => _isAtDesk
      ? switch (widget.player.parts.value.where((part) => part.contains(place)).firstOrNull?.type) {
          MediaSegmentType.intro => t('part_intro'),
          MediaSegmentType.outro => t('part_credits'),
          MediaSegmentType.recap => t('part_recap'),
          MediaSegmentType.preview => t('part_preview'),
          MediaSegmentType.commercial => t('part_commercial'),
          _ => null,
        }
      : null;

  Chapter? _chapterAt(Duration place) {
    final chapters = widget.player.chapters.value;
    return chapters.elementAtOrNull(max(0, chapters.indexAt(place)));
  }

  /// Better than nothing for a video without previews.
  Widget? _pictureOf(Chapter? chapter) => chapter?.picture == null
      ? null
      : AspectRatio(
          aspectRatio: 16 / 9,
          child: ArtworkImage(artwork: chapter!.picture, width: SeekPreviewImage.width, icon: AppIcons.movie),
        );

  /// A little more than is shown still beats stretching the next size down.
  int _previewPixels(BuildContext context) => (SeekPreviewImage.width * MediaQuery.devicePixelRatioOf(context)).ceil();
}

/// Whether it plays. At a desk this is a button, which shows what it does instead.
class _PlaySign extends StatelessWidget {
  const _PlaySign({required this.player});

  final QueuePlayer player;

  @override
  Widget build(BuildContext context) {
    final isPaused = player.playback.state.value.phase == PlaybackPhase.paused;
    final isButton = ServicesScope.of(context).platform.isAtDesk;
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
              ),
            ),
          ),
          if (bubble case final Widget bubble)
            Positioned(
              bottom: _height + 10,
              left: _placeBubble(span.shareOf(target ?? position) * constraints.maxWidth, constraints.maxWidth),
              width: SeekPreviewImage.width,
              child: bubble,
            ),
        ],
      ),
    ),
  );

  /// Above the mark, but never past the ends of the line.
  double _placeBubble(double mark, double width) =>
      (mark - SeekPreviewImage.width / 2).clamp(0, max(0, width - SeekPreviewImage.width));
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
  });

  static const _cutWidth = 3.0;

  /// Between these there is something to watch.
  final double first;
  final double last;

  final double progress;
  final double mark;

  /// Where chapters begin.
  final List<double> cuts;
  final List<({double from, double to})> parts;
  final bool hasFocus;

  @override
  void paint(Canvas canvas, Size size) {
    final thickness = hasFocus ? 9.0 : 7.0;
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
    if (hasFocus) {
      canvas.drawCircle(Offset(size.width * mark, middle), 11, Paint()..color = Palette.focus);
    }
  }

  @override
  bool shouldRepaint(_TrackPainter old) =>
      old.first != first ||
      old.last != last ||
      old.progress != progress ||
      old.mark != mark ||
      old.hasFocus != hasFocus ||
      old.cuts.length != cuts.length ||
      !listEquals(old.parts, parts);
}

/// What is at the mark.
class _Bubble extends StatelessWidget {
  const _Bubble({required this.text, required this.picture});

  final String text;
  final Widget? picture;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    spacing: 8,
    children: [
      if (picture case final Widget picture)
        DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(border: Border.all(color: Palette.focus, width: 2)),
          child: picture,
        ),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(color: Palette.surface, borderRadius: BorderRadius.circular(Sizes.radius)),
        child: Text(text, style: TextStyles.label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    ],
  );
}

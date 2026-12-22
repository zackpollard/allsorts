import 'dart:math';
import 'dart:ui' as ui;

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/observe.dart';
import '../../format.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../theme.dart';
import 'seek_preview.dart';

/// Where the video is. With focus on it, the remote moves the mark along it.
class Timeline extends StatefulWidget {
  const Timeline({super.key, required this.player, required this.scrubber, required this.focusNode});

  final QueuePlayer player;
  final Scrubber scrubber;
  final FocusNode focusNode;

  @override
  State<Timeline> createState() => _TimelineState();
}

class _TimelineState extends State<Timeline> {
  bool _hasFocus = false;

  Playback get _playback => widget.player.playback;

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
        [_playback.position, widget.scrubber.target, widget.player.chapters],
        builder: (context) {
          final target = widget.scrubber.target.value;
          final shown = target ?? _playback.position.value;
          final left = state.duration - shown;
          final style = TextStyles.label.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
          return Row(
            spacing: 18,
            children: [
              Icon(state.phase == PlaybackPhase.paused ? AppIcons.pause : AppIcons.play, size: 26, color: Palette.text),
              SizedBox(width: 74, child: Text(formatClock(shown), style: style)),
              Expanded(
                child: _Track(
                  duration: state.duration,
                  position: _playback.position.value,
                  target: target,
                  chapters: widget.player.chapters.value,
                  previews: previews,
                  hasFocus: _hasFocus,
                ),
              ),
              SizedBox(
                width: 82,
                child: Text(
                  state.duration == Duration.zero ? '' : '-${formatClock(left.isNegative ? Duration.zero : left)}',
                  style: style,
                  textAlign: TextAlign.right,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// A little more than is shown still beats stretching the next size down.
  int _previewPixels(BuildContext context) => (SeekPreviewImage.width * MediaQuery.devicePixelRatioOf(context)).ceil();
}

class _Track extends StatelessWidget {
  const _Track({
    required this.duration,
    required this.position,
    required this.target,
    required this.chapters,
    required this.previews,
    required this.hasFocus,
  });

  static const _height = 26.0;

  final Duration duration;
  final Duration position;

  /// Where the mark is while it is being moved.
  final Duration? target;
  final List<Chapter> chapters;
  final SeekPreviews? previews;
  final bool hasFocus;

  double _share(Duration place) =>
      duration == Duration.zero ? 0 : (place.inMilliseconds / duration.inMilliseconds).clamp(0, 1);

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
                progress: _share(position),
                mark: _share(target ?? position),
                cuts: [
                  for (final chapter in chapters)
                    if (chapter.start > Duration.zero) _share(chapter.start),
                ],
                hasFocus: hasFocus || target != null,
              ),
            ),
          ),
          if (target case final Duration target)
            Positioned(
              bottom: _height + 10,
              left: _placeBubble(_share(target) * constraints.maxWidth, constraints.maxWidth),
              width: SeekPreviewImage.width,
              child: _Bubble(position: target, previews: previews, chapters: chapters),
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
  const _TrackPainter({required this.progress, required this.mark, required this.cuts, required this.hasFocus});

  static const _cutWidth = 3.0;

  final double progress;
  final double mark;

  /// Where chapters begin.
  final List<double> cuts;
  final bool hasFocus;

  @override
  void paint(Canvas canvas, Size size) {
    final thickness = hasFocus ? 9.0 : 7.0;
    final middle = size.height / 2;
    final line = Rect.fromLTWH(0, middle - thickness / 2, size.width, thickness);
    Rect upTo(double share) => Rect.fromLTWH(0, line.top, size.width * share, thickness);

    canvas
      ..save()
      ..clipRRect(RRect.fromRectAndRadius(line, Radius.circular(thickness / 2)));
    for (final cut in cuts) {
      final x = size.width * cut;
      canvas.clipRect(Rect.fromLTWH(x - _cutWidth / 2, line.top, _cutWidth, thickness), clipOp: ui.ClipOp.difference);
    }
    canvas
      ..drawRect(line, Paint()..color = const Color(0x66FFFFFF))
      ..drawRect(upTo(max(progress, mark)), Paint()..color = Palette.accent.withValues(alpha: 0.45))
      ..drawRect(upTo(min(progress, mark)), Paint()..color = Palette.accent)
      ..restore();
    if (hasFocus) {
      canvas.drawCircle(Offset(size.width * mark, middle), 11, Paint()..color = Palette.focus);
    }
  }

  @override
  bool shouldRepaint(_TrackPainter old) =>
      old.progress != progress || old.mark != mark || old.hasFocus != hasFocus || old.cuts.length != cuts.length;
}

/// What is at the mark: a picture when there is one, the time, and the chapter.
class _Bubble extends StatelessWidget {
  const _Bubble({required this.position, required this.previews, required this.chapters});

  final Duration position;
  final SeekPreviews? previews;
  final List<Chapter> chapters;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    spacing: 8,
    children: [
      if (previews case final SeekPreviews previews)
        DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(border: Border.all(color: Palette.focus, width: 2)),
          child: SeekPreviewImage(previews: previews, position: position),
        ),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(color: Palette.surface, borderRadius: BorderRadius.circular(Sizes.radius)),
        child: Text(
          [formatClock(position), ?chapters.elementAtOrNull(max(0, chapters.indexAt(position)))?.name].join('   '),
          style: TextStyles.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ],
  );
}

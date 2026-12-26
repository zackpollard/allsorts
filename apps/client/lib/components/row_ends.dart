import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../icons.dart';
import '../input/hands.dart';
import '../theme.dart';
import 'observe.dart';

/// Arrows at the ends of a row that is longer than the screen, which fingers pull instead. The mouse has to be over it,
/// unless they are [isLasting].
class RowEnds extends StatefulWidget {
  const RowEnds({
    super.key,
    this.size = 44,
    this.margin = usualMargin,
    this.extent = 1,
    this.alignment = 0,
    this.isLasting = false,
    required this.child,
  });

  static const usualMargin = EdgeInsets.symmetric(horizontal: (Sizes.gutter - 44) / 2);

  /// How far the row takes to fade at its end, or beside an arrow that stays.
  static const _fade = 24.0;

  /// Of an arrow.
  final double size;

  /// Between an arrow and the end of the row.
  final EdgeInsetsGeometry margin;

  /// How wide each thing in the row is. A press ends at the start of one.
  final double extent;

  /// How high the arrows are, from -1 at the top to 1 at the bottom.
  final double alignment;

  /// Whether they stay for as long as there is more, and what is cut through fades away below them. For a row that people
  /// have to see all of. A cut picture says by itself that the row goes on, but half a word looks like a fault.
  final bool isLasting;

  /// Has one list from side to side somewhere in it.
  final Widget child;

  @override
  State<RowEnds> createState() => _RowEndsState();
}

class _RowEndsState extends State<RowEnds> {
  /// Goes in and out of the fade as it is.
  final _row = GlobalKey();
  ScrollPosition? _position;
  bool _isOver = false;
  bool _hasBefore = false;
  bool _hasAfter = false;

  bool _onNotification(Notification notification) {
    final BuildContext? list = switch (notification) {
      ScrollUpdateNotification(depth: 0, :final context) => context,
      ScrollMetricsNotification(depth: 0, :final context) => context,
      _ => null,
    };
    if (list == null || !mounted || !list.mounted) {
      return false;
    }

    final position = Scrollable.of(list).position;
    if (position.axis == Axis.horizontal) {
      _position = position;
      _look();
    }
    return false;
  }

  void _look() {
    final (hasBefore, hasAfter) = switch (_position) {
      final ScrollPosition position when position.hasContentDimensions => (
        position.pixels > position.minScrollExtent,
        position.pixels < position.maxScrollExtent,
      ),
      _ => (false, false),
    };
    if (hasBefore != _hasBefore || hasAfter != _hasAfter) {
      setState(() {
        _hasBefore = hasBefore;
        _hasAfter = hasAfter;
      });
    }
  }

  /// Shows what comes next, and a little of what was there.
  void _go(int direction) {
    final position = _position!;
    final page = position.viewportDimension * 0.8;
    final target = ((position.pixels + direction * page) / widget.extent).round() * widget.extent;
    unawaited(
      position.animateTo(
        target.clamp(position.minScrollExtent, position.maxScrollExtent),
        duration: scrollDuration * 2,
        curve: Curves.easeInOutCubic,
      ),
    );
  }

  /// A row with no page around it that the wheel would move.
  void _onSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !(_hasBefore || _hasAfter)) {
      return;
    }

    if (Scrollable.maybeOf(context, axis: Axis.vertical) == null) {
      GestureBinding.instance.pointerSignalResolver.register(
        event,
        (event) => _position!.pointerScroll((event as PointerScrollEvent).scrollDelta.dy),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return switch (Hands.of(context)) {
      null => widget.child,
      final hands => Observe(hands.inUse, builder: _build),
    };
  }

  Widget _build(BuildContext context, Hand hand) {
    // Across the room the arrows are only there while somebody points.
    final isForKeys = hand == Hand.keys && Hands.near(context) == null;
    final hasArrows = hand != Hand.finger && !isForKeys && (_isOver || widget.isLasting);
    final row = KeyedSubtree(key: _row, child: widget.child);
    return Listener(
      onPointerSignal: _onSignal,
      child: MouseRegion(
        onEnter: (_) => setState(() => _isOver = true),
        onExit: (_) => setState(() => _isOver = false),
        child: Stack(
          fit: StackFit.passthrough,
          clipBehavior: Clip.none,
          children: [
            NotificationListener(
              onNotification: _onNotification,
              child: widget.isLasting && !isForKeys && (_hasBefore || _hasAfter)
                  ? _fadeEnds(row, besideArrows: hasArrows)
                  : row,
            ),
            if (hasArrows && _hasBefore) _arrow(-1),
            if (hasArrows && _hasAfter) _arrow(1),
          ],
        ),
      ),
    );
  }

  Widget _fadeEnds(Widget row, {required bool besideArrows}) => ShaderMask(
    blendMode: BlendMode.dstIn,
    shaderCallback: (area) {
      final size = besideArrows ? widget.size : 0;
      final arrow = min(0.5, size / area.width);
      final fade = min(0.5, (size + RowEnds._fade) / area.width);
      final before = _hasBefore ? Palette.clear : Palette.background;
      final after = _hasAfter ? Palette.clear : Palette.background;
      return LinearGradient(
        begin: AlignmentDirectional.centerStart,
        end: AlignmentDirectional.centerEnd,
        colors: [before, Palette.background, Palette.background, after],
        stops: [arrow, fade, 1 - fade, 1 - arrow],
      ).createShader(area, textDirection: Directionality.of(context));
    },
    child: row,
  );

  Widget _arrow(int direction) {
    final isLeft = (direction < 0) == (Directionality.of(context) == TextDirection.ltr);
    return Positioned.fill(
      child: Align(
        alignment: AlignmentDirectional(direction.toDouble(), widget.alignment),
        child: Padding(
          padding: widget.margin,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: () => _go(direction),
              child: Container(
                width: widget.size,
                height: widget.size,
                decoration: const BoxDecoration(color: Palette.surfaceRaised, shape: BoxShape.circle),
                child: Icon(
                  isLeft ? AppIcons.arrowLeft : AppIcons.arrowRight,
                  size: widget.size * 0.7,
                  color: Palette.text,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

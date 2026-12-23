import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../constants.dart';

/// Scrolls a list to where its highlight is. The list is there from the start, so nothing before that is built, and
/// again each time more or less of it fits on the screen.
class HighlightScroll extends ScrollController {
  HighlightScroll(this._offsetIn) : super(keepScrollOffset: false);

  /// Where the list belongs, for how much of it is in view. May be past an end.
  final double Function(double viewport) _offsetIn;

  double get target => _offsetIn(position.viewportDimension).clamp(0, position.maxScrollExtent);

  /// Does nothing while there is no list.
  void reveal({Duration duration = scrollDuration}) {
    if (!hasClients) {
      return;
    }

    duration == Duration.zero
        ? jumpTo(target)
        : unawaited(animateTo(target, duration: duration, curve: Curves.easeOutCubic));
  }

  @override
  ScrollPosition createScrollPosition(ScrollPhysics physics, ScrollContext context, ScrollPosition? oldPosition) =>
      _HighlightPosition(physics: physics, context: context, oldPosition: oldPosition, offsetIn: _offsetIn);
}

class _HighlightPosition extends ScrollPositionWithSingleContext {
  _HighlightPosition({
    required super.physics,
    required super.context,
    required super.oldPosition,
    required this.offsetIn,
  }) : super(keepScrollOffset: false);

  final double Function(double viewport) offsetIn;

  /// Whether the list was just put in its place, without knowing yet how long it is.
  bool _isPlaced = false;

  @override
  bool applyViewportDimension(double viewportDimension) {
    if (hasViewportDimension && viewportDimension == this.viewportDimension) {
      return super.applyViewportDimension(viewportDimension);
    }

    super.applyViewportDimension(viewportDimension);
    final before = pixels;
    correctPixels(max(0, offsetIn(viewportDimension)));
    _isPlaced = true;
    return pixels == before;
  }

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    if (_isPlaced && pixels > maxScrollExtent) {
      correctPixels(maxScrollExtent);
      return false;
    }

    _isPlaced = false;
    return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
  }
}

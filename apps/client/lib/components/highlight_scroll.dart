import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../constants.dart';
import 'edges.dart';

// The Flutter that LG has for its TVs (3.47.9) leaves it out of its widgets.
export 'package:flutter/rendering.dart' show ScrollCacheExtent;

/// Knows whether a list was scrolled by hand, with the wheel, a finger or its bar, and not to show something.
class ListScroll extends ScrollController {
  ListScroll({this.onHand, super.keepScrollOffset}) {
    addListener(() => _ownMoves == 0 ? onHand?.call() : null);
  }

  /// Called each time it was. Whoever scrolls a list wants to go on from what they see now.
  final VoidCallback? onHand;

  /// How much at the foot of the list lies under something else, see [WithinEdges.lowerOf]. What is highlighted stays above
  /// that, and the list goes on for as much after its last line.
  double lower = 0;
  int _ownMoves = 0;

  /// Where the last own move goes.
  double _goal = 0;

  /// Where the list is, or will be once it has moved. Presses that come while it still moves count from there.
  double get destination => _ownMoves > 0 ? _goal : offset;

  /// Goes on by [distance], as far as there is something.
  void moveBy(double distance) => unawaited(
    animateTo(
      (destination + distance).clamp(0, position.maxScrollExtent),
      duration: scrollDuration,
      curve: Curves.easeOutCubic,
    ),
  );

  /// The line of the list to go on from instead of [line]: the same one as long as half of it is in sight, and otherwise
  /// the nearest that is there whole. Each takes [extent], and [before] is above the first.
  int lineInSight(int line, {required double extent, double before = 0}) {
    final top = (offset - before) / extent;
    final bottom = top + (position.viewportDimension - lower) / extent;
    if (line + 0.5 > top && line + 0.5 < bottom) {
      return line;
    }

    final middle = (top + bottom) ~/ 2;
    return max(0, line + 0.5 <= top ? min(top.ceil(), middle) : max(bottom.floor() - 1, middle));
  }

  @override
  void jumpTo(double value) {
    _goal = value;
    _ownMoves++;
    super.jumpTo(value);
    _ownMoves--;
  }

  @override
  Future<void> animateTo(double offset, {required Duration duration, required Curve curve}) async {
    _goal = offset;
    _ownMoves++;
    try {
      await super.animateTo(offset, duration: duration, curve: curve);
    } finally {
      _ownMoves--;
    }
  }
}

/// Can put its list in another place while that is laid out, so that it is never drawn where it was before.
class PlacedScroll extends ListScroll {
  PlacedScroll(this._findPlace, {super.onHand});

  /// Asked once it is known how high everything is. Null while the list is where it belongs, and never past its end.
  final double? Function() _findPlace;

  @override
  ScrollPosition createScrollPosition(ScrollPhysics physics, ScrollContext context, ScrollPosition? oldPosition) =>
      _PlacedPosition(physics: physics, context: context, oldPosition: oldPosition, findPlace: _findPlace);
}

class _PlacedPosition extends ScrollPositionWithSingleContext {
  _PlacedPosition({
    required super.physics,
    required super.context,
    required super.oldPosition,
    required this.findPlace,
  });

  final double? Function() findPlace;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    final place = findPlace();
    if (place == null || place == pixels) {
      return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
    }

    correctPixels(place);
    // A long list only guesses where its end is, and knows more once it is laid out there.
    if (place <= maxScrollExtent) {
      super.applyContentDimensions(minScrollExtent, maxScrollExtent);
    }
    return false;
  }
}

/// Scrolls a list to where its highlight is. The list is there from the start, so nothing before that is built, and
/// again each time more or less of it fits on the screen.
class HighlightScroll extends ListScroll {
  HighlightScroll(this._offsetIn, {double Function()? extentOf, bool Function()? isKept, super.onHand})
    : _extentOf = extentOf ?? (() => 0),
      _isKept = isKept ?? (() => false),
      super(keepScrollOffset: false);

  /// Where the list belongs, for how much of it is in sight. May be past an end.
  final double Function(double height) _offsetIn;

  /// How much each line takes, for a list where that can change.
  final double Function() _extentOf;

  /// Whether the list stays where it is although more or less of it is in sight, such as when a keyboard goes, or its lines
  /// are others.
  final bool Function() _isKept;

  double _offsetFor(double viewport) => _offsetIn(viewport - lower);

  double get target => _offsetFor(position.viewportDimension).clamp(0, position.maxScrollExtent);

  /// Does nothing while there is no list.
  void reveal({Duration duration = scrollDuration}) {
    if (!hasClients) {
      return;
    }

    duration == Duration.zero
        ? jumpTo(target)
        : unawaited(animateTo(target, duration: duration, curve: Curves.easeOutCubic));
  }

  /// Has a list that is about to be laid out begin at its highlight again, whatever would keep it where it is.
  void beginAnew() {
    for (final position in positions.cast<_HighlightPosition>()) {
      position._extent = null;
    }
  }

  @override
  ScrollPosition createScrollPosition(ScrollPhysics physics, ScrollContext context, ScrollPosition? oldPosition) =>
      _HighlightPosition(
        physics: physics,
        context: context,
        oldPosition: oldPosition,
        offsetIn: _offsetFor,
        extentOf: _extentOf,
        isKept: _isKept,
      );
}

class _HighlightPosition extends ScrollPositionWithSingleContext {
  _HighlightPosition({
    required super.physics,
    required super.context,
    required super.oldPosition,
    required this.offsetIn,
    required this.extentOf,
    required this.isKept,
  }) : super(keepScrollOffset: false);

  final double Function(double viewport) offsetIn;
  final double Function() extentOf;
  final bool Function() isKept;

  /// When the list was last laid out. Null while it has yet to be put in its place.
  double? _extent;

  /// Whether the list was just put in its place, without knowing yet how long it is.
  bool _isPlaced = false;

  @override
  bool applyViewportDimension(double viewportDimension) {
    final extent = extentOf();
    final stays = _extent != null && (isKept() || extent == _extent && viewportDimension == this.viewportDimension);
    _extent = extent;
    if (stays) {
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

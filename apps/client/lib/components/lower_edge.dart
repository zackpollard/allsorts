import 'package:flutter/widgets.dart';

import '../input/remote.dart';
import '../scope.dart';
import 'edges.dart';
import 'room.dart';
import 'room_text.dart';
import 'toasts.dart';
import 'way_back.dart';

/// What stands in front of the lower edge of a page: the places of the app, and above them what plays. The page goes on
/// under both. To its lists it looks as if the system had that much more there, so they end above it, and nobody else
/// counts heights. Where a page is low the places stand at its start instead.
///
/// With keys, down leads there from the end of a page. Up and Back lead back.
class LowerEdge extends StatefulWidget {
  const LowerEdge({super.key, this.places, this.strip, required this.child});

  /// Such as a [PlacesBar].
  final Widget? places;

  /// How high above the places, or the buttons of the system, the page begins to go out.
  static const fade = 46.0;

  /// How much of the foot of a page is not free for words.
  static double heightIn(BuildContext context) => switch (WithinEdges.lowerOf(context)) {
    0 => 0,
    final lower => lower + fade,
  };

  /// Such as a [PlayingStrip].
  final Widget? strip;
  final Widget child;

  @override
  State<LowerEdge> createState() => _LowerEdgeState();
}

class _LowerEdgeState extends State<LowerEdge> {
  static const _widestStrip = 720.0;
  static const _lowStripWidth = 340.0;
  static const _placesHeight = 64.0;

  /// The three buttons that Android can have there are higher than this, in its own units, and nothing dims what is behind
  /// them. A line to swipe on is lower, and a page may be seen there.
  static const _systemButtons = 40.0;

  /// Of its texts, which can be larger than usual.
  static const _stripLines = 34.0;

  final _pageNode = FocusNode();
  final _stripNode = FocusNode();
  final _placesNode = FocusNode();
  late final Toasts _toasts = ServicesScope.of(context).toasts;
  late Room _room;
  late double _growth;
  bool _isInside = false;

  /// Whether the places stand at the start.
  bool get _hasRail => _room.isLow && widget.places != null;

  /// Above what the system has there.
  double get _barHeight => widget.places == null || _room.isLow ? 0 : _placesHeight;

  double get _stripHeight =>
      switch (_room) {
        Room(isLow: true) => 54.0,
        Room(isNarrow: true) => 58.0,
        _ => 64.0,
      } +
      _stripLines * (_growth - 1);

  /// Between the strip and what is below it.
  double get _stripGap => switch (_room) {
    Room(isLow: true) => 2,
    _ when widget.places != null => 4,
    _ => 6,
  };

  bool get _hasSystemButtons {
    final view = View.of(context);
    return view.viewPadding.bottom / view.devicePixelRatio > _systemButtons;
  }

  double get _covered => _barHeight + (widget.strip == null ? 0 : _stripGap + _stripHeight);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _room = Room.of(context);
    _growth = RoomText.growthOf(context);
    _tellToasts();
  }

  @override
  void didUpdateWidget(LowerEdge old) {
    super.didUpdateWidget(old);
    if (widget.strip == null && _stripNode.hasFocus || widget.places == null && _placesNode.hasFocus) {
      _leave();
      // What goes away is not told that it lost the remote.
      _isInside = false;
    }
    _tellToasts();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _toasts.removeFoot(this));
    _pageNode.dispose();
    _stripNode.dispose();
    _placesNode.dispose();
    super.dispose();
  }

  /// Messages stand above it, unless another page covers this one.
  void _tellToasts() {
    final foot = TickerMode.valuesOf(context).enabled ? WithinEdges.lowerOf(context) + _covered : null;
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _toasts.setFoot(this, foot) : null);
  }

  bool _onPagePress(RemotePress press) =>
      !press.isRepeat &&
      switch (press.key) {
        RemoteKey.down => _enter(_stripNode) || !_hasRail && _enter(_placesNode),
        RemoteKey.left => _hasRail && _enter(_placesNode),
        _ => false,
      };

  bool _onStripPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.up:
        _leave();
        return true;
      case RemoteKey.down when !_hasRail:
        return _enter(_placesNode);
      case RemoteKey.left when _hasRail:
        return _enter(_placesNode);
      case _:
        return false;
    }
  }

  bool _onPlacesPress(RemotePress press) {
    if (press.key != (_hasRail ? RemoteKey.right : RemoteKey.up)) {
      return false;
    }

    _leave();
    return true;
  }

  /// Returns whether there is anything.
  static bool _enter(FocusNode node) {
    final first = node.traversalDescendants.firstOrNull;
    first?.requestFocus();
    return first != null;
  }

  /// Back to where the remote was before. That may be gone by now.
  void _leave() {
    final scope = _pageNode.enclosingScope!;
    for (final node in [_placesNode, _stripNode]) {
      if (node.hasFocus) {
        scope.focusedChild!.unfocus(disposition: UnfocusDisposition.previouslyFocusedChild);
        break;
      }
    }
    if (scope.focusedChild == null) {
      _enter(_pageNode);
    }
  }

  void _onInside(bool hasFocus) {
    final isInside = _stripNode.hasFocus || _placesNode.hasFocus;
    if (isInside != _isInside) {
      setState(() => _isInside = isInside);
    }
  }

  @override
  Widget build(BuildContext context) {
    final edges = WithinEdges.of(context);
    final rail = _hasRail ? Room.column : 0.0;
    return BackForKeys(
      isKept: _isInside,
      onBack: _leave,
      child: Stack(
        fit: StackFit.expand,
        children: [
          MoreEdges(
            more: EdgeInsetsDirectional.only(start: rail, bottom: _covered),
            child: RemoteArea(focusNode: _pageNode, canFocus: false, onPress: _onPagePress, child: widget.child),
          ),
          if (_covered > 0 && !_room.isLow || _hasSystemButtons)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: edges.bottom + _barHeight + LowerEdge.fade,
              child: const EdgeFade.below(length: LowerEdge.fade),
            ),
          if (widget.strip case final Widget strip)
            PositionedDirectional(
              key: const ValueKey('strip'),
              start: edges.start + rail + _stripMargin,
              end: edges.end + _stripMargin,
              bottom: edges.bottom + _barHeight + _stripGap,
              height: _stripHeight,
              child: Align(
                alignment: _room.isLow ? AlignmentDirectional.centerEnd : Alignment.center,
                child: SizedBox(
                  width: _room.isLow ? _lowStripWidth : _widestStrip,
                  height: double.infinity,
                  child: _area(_stripNode, _onStripPress, strip),
                ),
              ),
            ),
          if (widget.places case final Widget places)
            PositionedDirectional(
              key: const ValueKey('places'),
              start: 0,
              end: _hasRail ? null : 0,
              top: _hasRail ? 0 : null,
              bottom: 0,
              width: _hasRail ? edges.start + rail : null,
              height: _hasRail ? null : edges.bottom + _barHeight,
              child: Padding(
                padding: _hasRail
                    ? EdgeInsetsDirectional.only(start: edges.start, bottom: edges.bottom)
                    : EdgeInsetsDirectional.fromSTEB(edges.start, 0, edges.end, edges.bottom),
                child: _area(_placesNode, _onPlacesPress, places),
              ),
            ),
        ],
      ),
    );
  }

  double get _stripMargin => switch (_room) {
    Room(isLow: true) => 12,
    Room(isNarrow: true) => 8,
    _ => 16,
  };

  Widget _area(FocusNode node, bool Function(RemotePress press) onPress, Widget child) =>
      RemoteArea(focusNode: node, canFocus: false, onPress: onPress, onFocusChange: _onInside, child: child);
}

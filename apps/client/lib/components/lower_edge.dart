import 'package:flutter/widgets.dart';

import '../input/remote.dart';
import '../scope.dart';
import '../theme.dart';
import 'edges.dart';
import 'measured.dart';
import 'room.dart';
import 'room_text.dart';
import 'toasts.dart';
import 'way_back.dart';

/// What stands in front of the lower edge of a page: the places of the app, above them what plays, and above that what the
/// page has there for a while, see [AtLowerEdge]. The page goes on under all of it. To its lists it looks as if the system
/// had that much more there, so they end above it, and nobody else counts heights. Where a page is low the places stand at
/// its start instead.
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
  static const _widestFoot = 860.0;
  static const _footGap = 6.0;

  /// The three buttons that Android can have there are higher than this, in its own units, and nothing dims what is behind
  /// them. A line to swipe on is lower, and a page may be seen there.
  static const _systemButtons = 40.0;

  /// Of its texts, which can be larger than usual.
  static const _stripLines = 34.0;

  final _pageNode = FocusNode();
  final _stripNode = FocusNode();
  final _placesNode = FocusNode();
  final _footNode = FocusNode();

  /// By the page that has it, because pages can lie beside each other. The last one is there.
  final _feet = <Object, Widget>{};
  double _footHeight = 0;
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

  Widget? get _foot => _feet.values.lastOrNull;

  /// Of what is there for good.
  double get _standing => _barHeight + (widget.strip == null ? 0 : _stripGap + _stripHeight);

  double get _covered => _standing + (_foot == null ? 0 : _footGap + _footHeight);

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
    _footNode.dispose();
    _stripNode.dispose();
    _placesNode.dispose();
    super.dispose();
  }

  /// Messages stand above it, unless another page covers this one.
  void _tellToasts() {
    final foot = TickerMode.valuesOf(context).enabled ? WithinEdges.lowerOf(context) + _covered : null;
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _toasts.setFoot(this, foot) : null);
  }

  /// The keys stay there when something else is, and go back to the page with the last of it.
  void _setFoot(Object page, Widget? foot) {
    if (_feet[page] == foot) {
      return;
    }

    final hadFocus = _footNode.hasFocus;
    setState(() => foot == null ? _feet.remove(page) : _feet[page] = foot);
    _tellToasts();
    if (_foot == null) {
      _footHeight = 0;
      return hadFocus ? _leave() : null;
    }

    if (hadFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_footNode.hasFocus) {
          _enter(_footNode);
        }
      });
    }
  }

  void _onFootHeight(double height) {
    if (height != _footHeight) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _foot != null) {
          setState(() => _footHeight = height);
          _tellToasts();
        }
      });
    }
  }

  bool _onPagePress(RemotePress press) =>
      !press.isRepeat &&
      switch (press.key) {
        RemoteKey.down => _enter(_footNode) || _enter(_stripNode) || !_hasRail && _enter(_placesNode),
        RemoteKey.left => _hasRail && _enter(_placesNode),
        _ => false,
      };

  bool _onFootPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.up:
        _leave();
        return true;
      case RemoteKey.down:
        return _enter(_stripNode) || !_hasRail && _enter(_placesNode);
      case _:
        return false;
    }
  }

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
    for (final node in [_placesNode, _stripNode, _footNode]) {
      if (node.hasFocus) {
        // It may have been at several things there.
        while (scope.focusedChild?.ancestors.contains(node) ?? false) {
          scope.focusedChild!.unfocus(disposition: UnfocusDisposition.previouslyFocusedChild);
        }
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
            child: RemoteArea(
              focusNode: _pageNode,
              canFocus: false,
              onPress: _onPagePress,
              child: _EdgeScope(edge: this, child: widget.child),
            ),
          ),
          if (_standing > 0 && !_room.isLow || _hasSystemButtons)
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
          if (_foot case final Widget foot)
            PositionedDirectional(
              key: const ValueKey('foot'),
              start: edges.start + rail + _stripMargin,
              end: edges.end + _stripMargin,
              bottom: edges.bottom + _standing + _footGap,
              child: Center(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: _widestFoot),
                  child: Measured(
                    onHeight: _onFootHeight,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Palette.surfaceRaised,
                        borderRadius: BorderRadius.circular(Sizes.radius),
                      ),
                      child: RemoteArea(focusNode: _footNode, canFocus: false, onPress: _onFootPress, child: foot),
                    ),
                  ),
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

class _EdgeScope extends InheritedWidget {
  const _EdgeScope({required this.edge, required super.child});

  final _LowerEdgeState edge;

  @override
  bool updateShouldNotify(_EdgeScope old) => edge != old.edge;
}

/// Puts the [foot] of a page in front of the lower edge around it, for as long as there is one and the page is in front.
class AtLowerEdge extends StatefulWidget {
  const AtLowerEdge({super.key, required this.foot, required this.child});

  final Widget? foot;
  final Widget child;

  @override
  State<AtLowerEdge> createState() => _AtLowerEdgeState();
}

class _AtLowerEdgeState extends State<AtLowerEdge> {
  late _LowerEdgeState _edge;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _edge = context.dependOnInheritedWidgetOfExactType<_EdgeScope>()!.edge;
    _tell();
  }

  @override
  void didUpdateWidget(AtLowerEdge old) {
    super.didUpdateWidget(old);
    _tell();
  }

  @override
  void dispose() {
    _put(null);
    super.dispose();
  }

  void _tell() => _put(TickerMode.valuesOf(context).enabled ? widget.foot : null);

  /// After this frame, in which the edge around it may have been built already.
  void _put(Widget? foot) {
    final edge = _edge;
    WidgetsBinding.instance.addPostFrameCallback((_) => edge.mounted ? edge._setFoot(this, foot) : null);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

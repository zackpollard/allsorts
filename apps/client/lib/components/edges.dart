import 'dart:math';

import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../theme.dart';
import 'room.dart';

/// Where the buttons of the window lie in front of the app, in units of the canvas. Null while there are none, as on
/// every TV and on a computer.
class WindowButtons extends InheritedWidget {
  const WindowButtons({super.key, required this.place, required super.child});

  final Rect? place;

  static Rect? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<WindowButtons>()?.place;

  @override
  bool updateShouldNotify(WindowButtons old) => place != old.place;
}

/// Keeps a page clear of what the system has in front of it: a notch, a bar, the buttons of the window. Inside, the page
/// takes what is left for the whole screen. A page that fills the screen asks [of] what to keep free of words and
/// buttons, and [MediaQuery.viewInsets] how much of it the keyboard of the system hides.
class WithinEdges extends StatelessWidget {
  const WithinEdges({super.key, this.reachesStart = true, required this.child}) : _isBelow = false;

  /// Only below what is at the top. Rows and lists reach the other edges, so the page itself keeps the sides free with
  /// [Room.marginsOf], and ends its lists above the lower edge with [lowerOf]. What it has behind everything else still
  /// goes up to the top with [BehindEdges].
  const WithinEdges.below({super.key, required this.child}) : reachesStart = true, _isBelow = true;

  /// Whether it goes all across the screen. A panel at its end does not, and need not care what is at its start.
  final bool reachesStart;
  final bool _isBelow;
  final Widget child;

  /// How much there is at the foot of the screen that a list goes on under and ends above, in units of the canvas.
  static double lowerOf(BuildContext context) => MediaQuery.viewPaddingOf(context).bottom;

  /// The three buttons that Android can have there are higher than this, in its own units, and nothing dims what is behind
  /// them. A line to swipe on is lower, and a page may be seen there.
  static const _systemButtons = 40.0;

  static bool hasButtonsOf(BuildContext context) {
    final view = View.of(context);
    return view.viewPadding.bottom / view.devicePixelRatio > _systemButtons;
  }

  /// What the system has on each side, in units of the canvas. The buttons of the window count for the top.
  static EdgeInsetsDirectional of(BuildContext context) {
    final sides = MediaQuery.viewPaddingOf(context);
    final (start, end) = switch (Directionality.of(context)) {
      TextDirection.ltr => (sides.left, sides.right),
      TextDirection.rtl => (sides.right, sides.left),
    };
    return EdgeInsetsDirectional.fromSTEB(
      start,
      max(sides.top, WindowButtons.of(context)?.bottom ?? 0),
      end,
      sides.bottom,
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final all = of(context).copyWith(start: reachesStart ? null : 0);
    final edges = _isBelow ? EdgeInsetsDirectional.only(top: all.top) : all;
    final left = _isBelow ? media.viewPadding.copyWith(top: 0) : EdgeInsets.zero;
    return CustomPaint(
      painter: _isBelow && edges.top > 0 ? _TopPainter(edges.top) : null,
      child: Padding(
        padding: edges,
        child: MediaQuery(
          data: media.copyWith(
            size: edges.deflateSize(media.size),
            padding: left,
            viewPadding: left,
            viewInsets: media.viewInsets.copyWith(bottom: max(0, media.viewInsets.bottom - edges.bottom)),
          ),
          child: _Above(
            height: edges.top,
            child: WindowButtons(place: null, child: child),
          ),
        ),
      ),
    );
  }
}

/// Nothing else of a page is up there. Without it one could see the page before, or nothing at all.
class _TopPainter extends CustomPainter {
  const _TopPainter(this.height);

  final double height;

  @override
  void paint(Canvas canvas, Size size) =>
      canvas.drawRect(Offset.zero & Size(size.width, height), Paint()..color = Palette.background);

  @override
  bool shouldRepaint(_TopPainter old) => height != old.height;
}

/// How much [WithinEdges] keeps free above what is in it.
class _Above extends InheritedWidget {
  const _Above({required this.height, required super.child});

  final double height;

  static double of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_Above>()?.height ?? 0;

  @override
  bool updateShouldNotify(_Above old) => height != old.height;
}

/// Fills the room it is given, and what is above that up to the top of the screen, for the picture behind a page.
class BehindEdges extends StatelessWidget {
  const BehindEdges({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => CustomSingleChildLayout(delegate: _UpToTop(_Above.of(context)), child: child);
}

class _UpToTop extends SingleChildLayoutDelegate {
  const _UpToTop(this.above);

  final double above;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.tight(constraints.biggest + Offset(0, above));

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(0, -above);

  @override
  bool shouldRelayout(_UpToTop old) => above != old.above;
}

/// Has a page keep that much more free at its edges than the system wants, for something of the app that stands there.
class MoreEdges extends StatelessWidget {
  const MoreEdges({super.key, required this.more, required this.child});

  final EdgeInsetsDirectional more;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final more = this.more.resolve(Directionality.of(context));
    return MediaQuery(
      data: media.copyWith(padding: media.padding + more, viewPadding: media.viewPadding + more),
      child: child,
    );
  }
}

/// Goes into a [Stack] between a page and what stands in its place at the top while the page scrolls there. Up to the
/// top of the screen there is nothing to be seen of the page then.
class FadeUnderTop extends StatelessWidget {
  const FadeUnderTop({super.key, required this.isShown, required this.height, required this.length});

  /// Whether the page has scrolled there.
  final bool isShown;

  /// From the top of the page to where it is all there again.
  final double height;

  /// How much of that it takes to go out.
  final double length;

  @override
  Widget build(BuildContext context) => Positioned(
    top: 0,
    left: 0,
    right: 0,
    height: height,
    child: AnimatedOpacity(
      opacity: isShown ? 1 : 0,
      duration: scrollDuration,
      child: BehindEdges(child: EdgeFade.above(length: length)),
    ),
  );
}

/// Lets a page go out where it scrolls under something at an edge, instead of cutting it off there.
class EdgeFade extends StatelessWidget {
  const EdgeFade.above({super.key, required this.length}) : ground = Palette.background, _isAbove = true;

  const EdgeFade.below({super.key, required this.length, this.ground = Palette.background}) : _isAbove = false;

  /// Up to where the page is all gone.
  final double length;

  /// What the page stands on.
  final Color ground;
  final bool _isAbove;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: LayoutBuilder(
      builder: (context, room) => DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: _isAbove ? Alignment.bottomCenter : Alignment.topCenter,
            end: _isAbove ? Alignment.topCenter : Alignment.bottomCenter,
            colors: [ground.withValues(alpha: 0), ground],
            stops: [0, min(1, length / room.maxHeight)],
          ),
        ),
      ),
    ),
  );
}

import 'dart:math';

import 'package:flutter/widgets.dart';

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
  const WithinEdges({super.key, this.reachesStart = true, required this.child});

  /// Whether it goes all across the screen. A panel at its end does not, and need not care what is at its start.
  final bool reachesStart;
  final Widget child;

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
    final edges = of(context).copyWith(start: reachesStart ? null : 0);
    return Padding(
      padding: edges,
      child: MediaQuery(
        data: media.copyWith(
          size: edges.deflateSize(media.size),
          padding: EdgeInsets.zero,
          viewPadding: EdgeInsets.zero,
          viewInsets: media.viewInsets.copyWith(bottom: max(0, media.viewInsets.bottom - edges.bottom)),
        ),
        child: WindowButtons(place: null, child: child),
      ),
    );
  }
}

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../theme.dart';
import 'hands.dart';

/// How lists scroll. An arm away each has a bar while anything but a finger moves it, and while the mouse is where that is.
/// Rows have arrows at their ends instead.
class ListBehavior extends ScrollBehavior {
  /// With the [hands] that are near, see [Hands.near].
  const ListBehavior({required this.hands, this.isPulled = false});

  /// Between a list and what lies over its edge.
  static const barRoom = _barWidth + 2 * _barMargin;
  static const _barWidth = 8.0;
  static const _barMargin = 4.0;

  /// Null across the room, where there are no bars.
  final Hands? hands;

  /// Whether fingers can pull at a list that is too short to scroll.
  final bool isPulled;

  /// A list inside another one leaves the fingers to that.
  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    final physics = super.getScrollPhysics(context);
    final isOutermost = isPulled && Scrollable.maybeOf(context, axis: Axis.vertical) == null;
    return isOutermost && (context.widget as Scrollable).axis == Axis.vertical
        ? AlwaysScrollableScrollPhysics(parent: physics)
        : physics;
  }

  /// An arm away the end of a list gives way, as elsewhere on such a device, instead of lighting up.
  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) =>
      hands != null && getPlatform(context) == TargetPlatform.android
      ? StretchingOverscrollIndicator(axisDirection: details.direction, child: child)
      : super.buildOverscrollIndicator(context, child, details);

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) =>
      hands != null && axisDirectionToAxis(details.direction) == Axis.vertical
      ? RawScrollbar(
          controller: details.controller,
          notificationPredicate: (notification) => notification.depth == 0 && !hands!.hasFinger,
          thickness: _barWidth,
          radius: const Radius.circular(_barWidth / 2),
          crossAxisMargin: _barMargin,
          mainAxisMargin: _barMargin,
          minThumbLength: 48,
          thumbColor: Palette.textMuted,
          child: child,
        )
      : child;

  @override
  bool shouldNotify(ListBehavior old) => old.hands != hands || old.isPulled != isPulled;
}

/// Turns the wheel for the list that is in use when there is none under the mouse, such as in the margin of a page.
void scrollListInUse(PointerSignalEvent event) {
  if (event is! PointerScrollEvent) {
    return;
  }

  GestureBinding.instance.pointerSignalResolver.register(event, (event) {
    final list = _findListInUse();
    if (list != null && list.position.hasContentDimensions) {
      list.position.pointerScroll((event as PointerScrollEvent).scrollDelta.dy);
    }
  });
}

/// Around what has focus, or in it: a whole list has focus, and not what is in it.
ScrollableState? _findListInUse() {
  final area = FocusManager.instance.primaryFocus?.context;
  if (area == null) {
    return null;
  }

  ScrollableState? list = Scrollable.maybeOf(area, axis: Axis.vertical);
  void find(Element element) {
    if (list != null) {
      return;
    }

    if (element case StatefulElement(:final ScrollableState state) when state.position.axis == Axis.vertical) {
      list = state;
      return;
    }

    element.visitChildElements(find);
  }

  area.visitChildElements(find);
  return list;
}

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../theme.dart';

/// How lists scroll. At a desk each has a bar while it moves, and while the mouse is where that is. Rows have arrows
/// at their ends instead.
class ListBehavior extends ScrollBehavior {
  const ListBehavior({required this.hasBars});

  /// Between a list and what lies over its edge.
  static const barRoom = _barWidth + 2 * _barMargin;
  static const _barWidth = 8.0;
  static const _barMargin = 4.0;

  final bool hasBars;

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) =>
      hasBars && axisDirectionToAxis(details.direction) == Axis.vertical
      ? RawScrollbar(
          controller: details.controller,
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
  bool shouldNotify(ListBehavior old) => old.hasBars != hasBars;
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

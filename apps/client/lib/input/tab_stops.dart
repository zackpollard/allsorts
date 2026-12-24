import 'package:flutter/widgets.dart';

import 'remote.dart';

/// Tab, or Shift and Tab.
class TabPress {
  const TabPress({required this.isForward, this.isEntering = false});

  final bool isForward;

  /// Whether it comes from elsewhere on the page.
  final bool isEntering;

  /// Where it leads from [index] among [count] things. Null where it leaves them.
  int? from(int index, {required int count}) {
    final next = switch (isEntering) {
      true => isForward ? 0 : count - 1,
      false => index + (isForward ? 1 : -1),
    };
    return next >= 0 && next < count ? next : null;
  }
}

/// Goes to the next thing on the page in front that Tab stops at, or to the one before. After the last comes the first.
void goToTabStop({required bool isForward}) {
  final focus = FocusManager.instance.primaryFocus;
  final page = focus?.nearestScope;
  if (focus == null || page == null) {
    return;
  }

  final press = TabPress(isForward: isForward);
  final around = [focus, ...focus.ancestors.takeWhile((node) => node != page)];
  final hasGoneOn = around.any((node) => _areaOf(node)?.onTab?.call(press) ?? false) || goAmongTabStops(page, press);
  if (!hasGoneOn) {
    goAmongTabStops(page, TabPress(isForward: isForward, isEntering: true));
  }
}

/// Goes on inside [node], which has other areas in it. Returns whether there was one more.
bool goAmongTabStops(FocusNode node, TabPress press) {
  final stops = _ReadingOrder().sort(_stopsIn(node), node);
  final next = press.from(stops.indexWhere((stop) => stop.hasFocus), count: stops.length);
  if (next != null) {
    enterTabStop(stops[next], press);
  }
  return next != null;
}

/// Goes to [node], and there to the first thing that Tab stops at. With Shift that is the last.
void enterTabStop(FocusNode node, TabPress press) {
  final entering = TabPress(isForward: press.isForward, isEntering: true);
  void enter() => (_areaOf(node)?.onTab ?? (press) => goAmongTabStops(node, press))(entering);

  node.requestFocus();
  // What was out of sight is only there with the next frame.
  node.parent == null ? WidgetsBinding.instance.addPostFrameCallback((_) => enter()) : enter();
}

/// What sees to its own stops counts as one here. Of what only has others in it, those count.
Iterable<FocusNode> _stopsIn(FocusNode node) sync* {
  for (final child in node.children) {
    final inside = _areaOf(child)?.onTab == null ? _stopsIn(child).toList() : const <FocusNode>[];
    if (inside.isNotEmpty) {
      yield* inside;
    } else if (child is! FocusScopeNode && child.canRequestFocus && !child.skipTraversal) {
      yield child;
    }
  }
}

/// Whether something shows that [node] has the focus, which a video does not.
bool isHighlighted(FocusNode node) => _areaOf(node)?.onFocusChange != null;

RemoteArea? _areaOf(FocusNode node) {
  if (node.parent == null) {
    // Its place is still to be built, or was scrolled away.
    return null;
  }

  RemoteArea? area;
  node.context?.visitAncestorElements((parent) {
    area = switch (parent.widget) {
      final RemoteArea widget => widget,
      _ => null,
    };
    return false;
  });
  return area;
}

class _ReadingOrder extends ReadingOrderTraversalPolicy {
  List<FocusNode> sort(Iterable<FocusNode> nodes, FocusNode current) => [...sortDescendants(nodes, current)];
}

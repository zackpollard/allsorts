import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../constants.dart';

/// Notices when a list on a page has scrolled under what stands at the top of it. Below a row that stays in place, no list
/// ever does.
class UnderTop extends StatefulWidget {
  const UnderTop({
    super.key,
    this.top = 0,
    this.height = double.infinity,
    this.onChange,
    this.onScroll,
    required this.child,
  });

  /// Where that begins, from the top of [child], and how high it is. Any list on the page counts otherwise.
  final double top;
  final double height;
  final ValueChanged<bool>? onChange;

  /// Told how far such a list has scrolled, each time that it does.
  final ValueChanged<double>? onScroll;
  final Widget child;

  @override
  State<UnderTop> createState() => UnderTopState();
}

class UnderTopState extends State<UnderTop> {
  /// The list that is under it. Null while there is none.
  BuildContext? _under;

  /// Leads that list back to its start.
  void goToTop() {
    if (_under case final BuildContext list when list.mounted) {
      unawaited(Scrollable.of(list).position.animateTo(0, duration: scrollDuration, curve: Curves.easeOutCubic));
    }
  }

  /// A list also gets elsewhere without scrolling: when what is above changes, or another list takes its place.
  bool _onNotification(Notification notification) {
    switch (notification) {
      case ScrollUpdateNotification(depth: 0, :final metrics, :final BuildContext context) ||
          ScrollMetricsNotification(depth: 0, :final metrics, :final context):
        _place(context, metrics);
    }
    return false;
  }

  void _place(BuildContext list, ScrollMetrics metrics) {
    if (!mounted || !list.mounted || metrics.axis != Axis.vertical) {
      return;
    }

    final view = list.findRenderObject()! as RenderBox;
    final start = view.localToGlobal(Offset.zero, ancestor: context.findRenderObject()).dy;
    final canGetUnder = start < widget.top + widget.height;
    if (canGetUnder) {
      widget.onScroll?.call(metrics.extentBefore);
    }
    final isUnder = canGetUnder && metrics.extentBefore > widget.top;
    // One beside it says nothing about the one that is under it.
    if (isUnder ? _under == list : _under != list) {
      return;
    }

    _setUnder(isUnder ? list : null);
    _watch();
  }

  void _setUnder(BuildContext? list) {
    final wasUnder = _under != null;
    _under = list;
    if (wasUnder != (list != null)) {
      widget.onChange?.call(list != null);
    }
  }

  /// A list that goes away tells nobody.
  void _watch() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || _under == null) {
      return;
    }

    if (_under!.mounted) {
      return _watch();
    }

    widget.onScroll?.call(0);
    _setUnder(null);
  });

  @override
  Widget build(BuildContext context) => NotificationListener(onNotification: _onNotification, child: widget.child);
}

/// How far a page has scrolled, for the picture behind it. Null where that stays in its place.
class PageScroll extends InheritedWidget {
  const PageScroll({super.key, required this.length, required super.child});

  final ValueListenable<double>? length;

  static ValueListenable<double>? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PageScroll>()?.length;

  @override
  bool updateShouldNotify(PageScroll old) => length != old.length;
}

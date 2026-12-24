import 'package:flutter/widgets.dart';

/// Notices when a list on a page has scrolled under what stands at the top of it. Below a row that stays in place, no list
/// ever does.
class UnderTop extends StatefulWidget {
  const UnderTop({super.key, required this.top, required this.height, required this.onChange, required this.child});

  /// Where that begins, from the top of [child], and how high it is.
  final double top;
  final double height;
  final ValueChanged<bool> onChange;
  final Widget child;

  @override
  State<UnderTop> createState() => _UnderTopState();
}

class _UnderTopState extends State<UnderTop> {
  /// The list that is under it. Null while there is none.
  BuildContext? _under;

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
    final isUnder = start < widget.top + widget.height && metrics.extentBefore > widget.top;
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
      widget.onChange(list != null);
    }
  }

  /// A list that goes away tells nobody.
  void _watch() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || _under == null) {
      return;
    }

    _under!.mounted ? _watch() : _setUnder(null);
  });

  @override
  Widget build(BuildContext context) => NotificationListener(onNotification: _onNotification, child: widget.child);
}

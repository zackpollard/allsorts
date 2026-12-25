import 'dart:async';

import 'package:flutter/widgets.dart';

/// A page beside others that are kept. Nothing moves on one that is not [isShown], the remote does not get there, and what
/// it would do because something changed or time went by waits. See [whenShown].
class KeptPage extends StatefulWidget {
  const KeptPage({super.key, required this.isShown, required this.child});

  final bool isShown;
  final Widget child;

  /// Does something for what is there [context], at once or when the page around that is shown again. Only a page that is
  /// kept beside others ever waits, and never one that another lies over. However often it was wanted, it is done once
  /// then. So give it a method, and not a new function each time.
  static void whenShown(BuildContext context, VoidCallback act) {
    final page = context.getInheritedWidgetOfExactType<_KeptScope>()?.page;
    if (page == null || page._isOpen) {
      return act();
    }

    page._due[act] = context;
  }

  @override
  State<KeptPage> createState() => _KeptPageState();
}

class _KeptPageState extends State<KeptPage> {
  /// What waits, and for whom.
  final _due = <VoidCallback, BuildContext>{};

  /// Whether nothing has to wait any more.
  late bool _isOpen = widget.isShown;

  @override
  void didUpdateWidget(KeptPage old) {
    super.didUpdateWidget(old);
    if (!widget.isShown) {
      _isOpen = false;
    } else if (!_isOpen) {
      // It first appears as it was left. Others notice after the same frame that they are back, and may want the same.
      WidgetsBinding.instance.addPostFrameCallback((_) => scheduleMicrotask(_catchUp));
    }
  }

  void _catchUp() {
    if (!mounted || !widget.isShown || _isOpen) {
      return;
    }

    _isOpen = true;
    final due = {..._due};
    _due.clear();
    for (final MapEntry(key: act, value: context) in due.entries) {
      if (context.mounted) {
        act();
      }
    }
  }

  @override
  Widget build(BuildContext context) => _KeptScope(
    page: this,
    child: Offstage(
      offstage: !widget.isShown,
      child: TickerMode(
        enabled: widget.isShown,
        child: ExcludeFocus(excluding: !widget.isShown, child: widget.child),
      ),
    ),
  );
}

class _KeptScope extends InheritedWidget {
  const _KeptScope({required this.page, required super.child});

  final _KeptPageState page;

  @override
  bool updateShouldNotify(_KeptScope old) => false;
}

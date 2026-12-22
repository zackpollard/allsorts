import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../scope.dart';

/// Keeps the screensaver away while [child] is on screen and nothing is in front of it, because it is worth looking at
/// without touching the remote. With [limit] no longer than that after the last key.
class StayAwake extends StatefulWidget {
  const StayAwake({super.key, this.isActive = true, this.limit, required this.child});

  final bool isActive;
  final Duration? limit;
  final Widget child;

  @override
  State<StayAwake> createState() => _StayAwakeState();
}

class _StayAwakeState extends State<StayAwake> {
  late final IdleWatch _idle = ServicesScope.of(context).idle;
  void Function()? _stop;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _apply();
  }

  @override
  void didUpdateWidget(StayAwake old) {
    super.didUpdateWidget(old);
    _apply();
  }

  void _apply() {
    if (widget.isActive && (ModalRoute.isCurrentOf(context) ?? true)) {
      _stop ??= switch (widget.limit) {
        null => _idle.stayAwake(),
        final limit => _idle.leaveTime(limit),
      };
    } else {
      _end();
    }
  }

  void _end() {
    _stop?.call();
    _stop = null;
  }

  @override
  void dispose() {
    _end();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

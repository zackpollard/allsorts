import 'package:flutter/widgets.dart';

import '../scope.dart';

/// Keeps the screensaver away while [child] is on screen, because it is worth looking at without
/// touching the remote.
class StayAwake extends StatefulWidget {
  const StayAwake({super.key, required this.child});

  final Widget child;

  @override
  State<StayAwake> createState() => _StayAwakeState();
}

class _StayAwakeState extends State<StayAwake> {
  late final void Function() _stop;

  @override
  void initState() {
    super.initState();
    _stop = ServicesScope.of(context).idle.stayAwake();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

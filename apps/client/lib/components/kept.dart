import 'package:flutter/widgets.dart';

/// Leaves its child alone until it [looks] different. For what stands beside something that changes with every press.
class Kept extends StatefulWidget {
  const Kept({super.key, required this.looks, required this.builder});

  /// Everything the child is built from that can change, as a record. Of a function that is what it returns, because
  /// the function itself stays the same one.
  final Object looks;
  final Widget Function() builder;

  @override
  State<Kept> createState() => _KeptState();
}

class _KeptState extends State<Kept> {
  Widget? _child;

  @override
  void didUpdateWidget(Kept old) {
    super.didUpdateWidget(old);
    if (old.looks != widget.looks) {
      _child = null;
    }
  }

  @override
  Widget build(BuildContext context) => _child ??= widget.builder();
}

import 'package:flutter/widgets.dart';

/// One of the things in an area that a mouse or a finger can press. The remote moves the highlight of the area instead,
/// so this has no focus of its own.
class Pressable extends StatelessWidget {
  const Pressable({super.key, required this.onPress, required this.child});

  /// The same as select there. Null while there is nothing to press.
  final VoidCallback? onPress;
  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(behavior: HitTestBehavior.opaque, onTap: onPress, child: child);
}

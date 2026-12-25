import 'package:flutter/widgets.dart';

import '../theme.dart';
import 'pressable.dart';

/// Something to press, with its sign alone.
class HandTool {
  const HandTool({required this.icon, required this.label, required this.onPress});

  final IconData icon;
  final String label;

  /// Null while there is nothing to do.
  final VoidCallback? onPress;
}

/// A round button under a finger. Keys go along the line and the buttons with names instead.
class HandButton extends StatelessWidget {
  const HandButton({
    super.key,
    required this.label,
    required this.onPress,
    this.onHold,
    this.size = 56,
    this.ground = Palette.clear,
    required this.child,
  });

  HandButton.tool(HandTool tool, {super.key, this.size = 56, this.ground = Palette.clear, double iconSize = 26})
    : label = tool.label,
      onPress = tool.onPress,
      onHold = null,
      child = Icon(tool.icon, size: iconSize, color: Palette.text);

  static const _idle = 0.35;

  final String label;
  final VoidCallback? onPress;

  /// For a finger that stays on it.
  final VoidCallback? onHold;
  final double size;
  final Color ground;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    enabled: onPress != null,
    label: label,
    onTap: onPress,
    excludeSemantics: true,
    child: Pressable(
      onPress: onPress,
      onHold: onHold,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: ground, shape: BoxShape.circle),
        child: Opacity(opacity: onPress == null ? _idle : 1, child: child),
      ),
    ),
  );
}

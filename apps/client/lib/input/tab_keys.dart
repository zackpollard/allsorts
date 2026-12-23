import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Tab and Shift+Tab go through what is on a page, as they do wherever people type. Everywhere else the arrows are enough.
class TabKeys extends StatelessWidget {
  const TabKeys({super.key, required this.child});

  static const _shortcuts = {
    SingleActivator(LogicalKeyboardKey.tab): NextFocusIntent(),
    SingleActivator(LogicalKeyboardKey.tab, shift: true): PreviousFocusIntent(),
  };

  final Widget child;

  @override
  Widget build(BuildContext context) => Shortcuts(shortcuts: _shortcuts, child: child);
}

import 'package:flutter/widgets.dart';

/// Keeps the remote on the screen in front. One behind it may still be loading, or lose what the remote was on. Where
/// it then wants the remote counts once someone comes back to it, and not before.
class FrontScreen extends StatefulWidget {
  const FrontScreen({super.key, required this.navigator, required this.child});

  final GlobalKey<NavigatorState> navigator;
  final Widget child;

  @override
  State<FrontScreen> createState() => _FrontScreenState();
}

class _FrontScreenState extends State<FrontScreen> {
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_takeBack);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_takeBack);
    super.dispose();
  }

  void _takeBack() {
    final navigator = widget.navigator.currentState;
    if (navigator == null || !navigator.focusNode.hasFocus) {
      return;
    }

    // One that was only just opened is not there yet, and gets the remote by itself.
    if (_frontOf(navigator)?.subtreeContext case final BuildContext context) {
      final scope = FocusScope.of(context, createDependency: false);
      if (!scope.hasFocus) {
        scope.requestFocus();
      }
    }
  }

  static ModalRoute<void>? _frontOf(NavigatorState navigator) {
    ModalRoute<void>? front;
    navigator.popUntil((route) {
      front = route is ModalRoute<void> ? route : null;
      return true;
    });
    return front;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

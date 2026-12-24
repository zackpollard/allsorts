import 'package:flutter/widgets.dart';

import '../input/remote.dart';
import 'message_panel.dart';
import 'sheet.dart';
import 'spinner.dart';

/// Says why there is nothing to see, and holds the remote meanwhile.
class QuietPanel extends StatefulWidget {
  const QuietPanel({super.key, required this.message, required this.focusNode, this.icon});

  final String message;
  final IconData? icon;
  final FocusNode focusNode;

  @override
  State<QuietPanel> createState() => _QuietPanelState();
}

class _QuietPanelState extends State<QuietPanel> {
  bool _hasFocus = false;

  @override
  Widget build(BuildContext context) => RemoteArea(
    focusNode: widget.focusNode,
    isAutofocused: true,
    onPress: (_) => false,
    onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
    child: MessagePanel(message: widget.message, icon: widget.icon, isFocused: _hasFocus),
  );
}

/// Shown until something has loaded. Holds the remote meanwhile, because focus sent to what is not there yet would
/// come much later, and take the remote from wherever it is by then.
class LoadingPanel extends StatelessWidget {
  const LoadingPanel({super.key, this.focusNode});

  /// What the content takes later. Without it there is nothing to go to yet.
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    const spinner = InMiddle(child: Spinner());
    return focusNode == null
        ? spinner
        : RemoteArea(focusNode: focusNode, isAutofocused: true, onPress: (_) => false, child: spinner);
  }
}

import 'package:flutter/widgets.dart';

import '../../components/message_panel.dart';
import '../../input/remote.dart';

/// Says why there is nothing to see, and holds the remote meanwhile.
class QuietPanel extends StatelessWidget {
  const QuietPanel({super.key, required this.message, required this.icon, required this.focusNode});

  final String message;
  final IconData icon;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) => RemoteArea(
    focusNode: focusNode,
    isAutofocused: true,
    onPress: (_) => false,
    child: MessagePanel(message: message, icon: icon),
  );
}

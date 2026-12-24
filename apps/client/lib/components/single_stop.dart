import 'package:flutter/widgets.dart';

import '../input/remote.dart';
import 'pressable.dart';

/// One thing by itself for the remote, a mouse and a finger, such as a line that opens a menu.
class SingleStop extends StatefulWidget {
  const SingleStop({
    super.key,
    required this.focusNode,
    this.isAutofocused = false,
    required this.onSelect,
    this.onHold,
    this.onPlay,
    required this.builder,
  });

  final FocusNode focusNode;
  final bool isAutofocused;
  final VoidCallback onSelect;
  final VoidCallback? onHold;

  /// For the play key. Returns whether it was used.
  final bool Function()? onPlay;
  final Widget Function(BuildContext context, {required bool isFocused}) builder;

  @override
  State<SingleStop> createState() => _SingleStopState();
}

class _SingleStopState extends State<SingleStop> {
  bool _hasFocus = false;

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.select:
        if (!press.isRepeat) {
          widget.onSelect();
        }
        return true;
      case RemoteKey.play || RemoteKey.playPause when !press.isRepeat:
        return widget.onPlay?.call() ?? false;
      case _:
        return false;
    }
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    focusNode: widget.focusNode,
    isAutofocused: widget.isAutofocused,
    onPress: _onPress,
    onHold: widget.onHold,
    onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
    child: Pressable(
      // There is nothing else here to go to.
      onHighlight: ({required isPointed}) {},
      onPress: widget.onSelect,
      onHold: widget.onHold,
      child: widget.builder(context, isFocused: _hasFocus),
    ),
  );
}

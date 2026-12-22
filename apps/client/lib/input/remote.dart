import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Every key our screens react to, whatever remote or keyboard it came from.
/// Back is not here: it arrives as a request to leave the current screen.
enum RemoteKey { up, down, left, right, select, playPause, play, pause, stop, forward, rewind, next, previous }

class RemotePress {
  const RemotePress(this.key, {required this.isRepeat});

  final RemoteKey key;

  /// Sent again and again while the key is held down.
  final bool isRepeat;
}

final _keys = {
  LogicalKeyboardKey.arrowUp: RemoteKey.up,
  LogicalKeyboardKey.arrowDown: RemoteKey.down,
  LogicalKeyboardKey.arrowLeft: RemoteKey.left,
  LogicalKeyboardKey.arrowRight: RemoteKey.right,
  LogicalKeyboardKey.select: RemoteKey.select,
  LogicalKeyboardKey.enter: RemoteKey.select,
  LogicalKeyboardKey.numpadEnter: RemoteKey.select,
  LogicalKeyboardKey.gameButtonA: RemoteKey.select,
  LogicalKeyboardKey.mediaPlayPause: RemoteKey.playPause,
  LogicalKeyboardKey.mediaPlay: RemoteKey.play,
  LogicalKeyboardKey.mediaPause: RemoteKey.pause,
  LogicalKeyboardKey.mediaStop: RemoteKey.stop,
  LogicalKeyboardKey.mediaFastForward: RemoteKey.forward,
  LogicalKeyboardKey.mediaRewind: RemoteKey.rewind,
  LogicalKeyboardKey.mediaTrackNext: RemoteKey.next,
  LogicalKeyboardKey.mediaTrackPrevious: RemoteKey.previous,
};

/// A part of the screen that can hold focus and react to the remote.
///
/// A whole shelf or grid is one area that moves its own highlight. That keeps
/// focus predictable however long the list is and whatever has been scrolled away.
class RemoteArea extends StatelessWidget {
  const RemoteArea({
    super.key,
    required this.onPress,
    required this.child,
    this.focusNode,
    this.isAutofocused = false,
    this.canFocus = true,
    this.onFocusChange,
    this.onCharacter,
    this.onErase,
  });

  /// Returns whether the press was used. Unused presses go to the area around this one.
  final bool Function(RemotePress press) onPress;
  final Widget child;
  final FocusNode? focusNode;
  final bool isAutofocused;
  final bool canFocus;
  final ValueChanged<bool>? onFocusChange;

  /// Typing on a real keyboard.
  final ValueChanged<String>? onCharacter;
  final VoidCallback? onErase;

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: focusNode,
    autofocus: isAutofocused,
    canRequestFocus: canFocus,
    onFocusChange: onFocusChange,
    onKeyEvent: (_, event) => _handle(event) ? KeyEventResult.handled : KeyEventResult.ignored,
    child: child,
  );

  bool _handle(KeyEvent event) {
    if (event is KeyUpEvent) {
      return false;
    }

    if (_keys[event.logicalKey] case final RemoteKey key) {
      return onPress(RemotePress(key, isRepeat: event is KeyRepeatEvent));
    }

    if (event.logicalKey == LogicalKeyboardKey.backspace && onErase != null) {
      onErase!();
      return true;
    }

    final character = event.character;
    if (onCharacter == null || character == null || character.isEmpty || character.codeUnitAt(0) < 0x20) {
      return false;
    }

    onCharacter!(character);
    return true;
  }
}

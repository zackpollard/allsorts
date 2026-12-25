import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../components/desk_text.dart';
import '../constants.dart';
import 'front_screen.dart';
import 'hands.dart';
import 'shortcuts.dart';
import 'tab_stops.dart';

/// Every key our screens react to, whatever remote or keyboard it came from. Where the language is
/// read from right to left the screen is mirrored, and so are left and right: right always goes on.
/// Back is not here: it arrives as a request to leave the current screen.
enum RemoteKey {
  up,
  down,
  left,
  right,
  select,
  playPause,
  play,
  pause,
  stop,
  forward,
  rewind,
  next,
  previous,
  channelUp,
  channelDown,
  louder,
  quieter,
  mute;

  /// Belongs to what plays, on every screen.
  bool get isMedia => switch (this) {
    playPause || play || pause || stop || forward || rewind || next || previous => true,
    _ => isLoudness,
  };

  bool get isLoudness => this == louder || this == quieter || this == mute;
}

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
  // Some remotes for Android have these in place of the two above.
  LogicalKeyboardKey.mediaSkipForward: RemoteKey.forward,
  LogicalKeyboardKey.mediaSkipBackward: RemoteKey.rewind,
  LogicalKeyboardKey.mediaTrackNext: RemoteKey.next,
  LogicalKeyboardKey.mediaTrackPrevious: RemoteKey.previous,
  LogicalKeyboardKey.channelUp: RemoteKey.channelUp,
  LogicalKeyboardKey.channelDown: RemoteKey.channelDown,
  LogicalKeyboardKey.pageUp: RemoteKey.channelUp,
  LogicalKeyboardKey.pageDown: RemoteKey.channelDown,
};

/// The numbers that Windows has for these two. Flutter takes them for ° and ± there (3.50.4). With the real ones comes a
/// character.
final _keysTakenForCharacters = {
  const LogicalKeyboardKey(0xB0): RemoteKey.next,
  const LogicalKeyboardKey(0xB1): RemoteKey.previous,
};

bool isMediaKey(LogicalKeyboardKey key) => _keys[key]?.isMedia ?? false;

/// Whether it is there to go to something on the page, or to press that.
bool isForHighlight(LogicalKeyboardKey key) =>
    key == LogicalKeyboardKey.tab || key == LogicalKeyboardKey.contextMenu || !(_keys[key]?.isMedia ?? true);

/// What people press for this on a keyboard, which rarely has keys for it.
final _letters = {
  LogicalKeyboardKey.space: RemoteKey.playPause,
  LogicalKeyboardKey.keyK: RemoteKey.playPause,
  LogicalKeyboardKey.keyJ: RemoteKey.rewind,
  LogicalKeyboardKey.keyL: RemoteKey.forward,
  LogicalKeyboardKey.keyM: RemoteKey.mute,
  LogicalKeyboardKey.add: RemoteKey.louder,
  // The key for plus on many keyboards, without Shift.
  LogicalKeyboardKey.equal: RemoteKey.louder,
  LogicalKeyboardKey.numpadAdd: RemoteKey.louder,
  LogicalKeyboardKey.minus: RemoteKey.quieter,
  LogicalKeyboardKey.numpadSubtract: RemoteKey.quieter,
};

final _digits = {
  for (var digit = 0; digit <= 9; digit++) ...{
    LogicalKeyboardKey(LogicalKeyboardKey.digit0.keyId + digit): '$digit',
    LogicalKeyboardKey(LogicalKeyboardKey.numpad0.keyId + digit): '$digit',
  },
};

/// What channel numbers are typed with.
final _numbers = {
  ..._digits,
  for (final key in [
    LogicalKeyboardKey.minus,
    LogicalKeyboardKey.period,
    LogicalKeyboardKey.numpadSubtract,
    LogicalKeyboardKey.numpadDecimal,
  ])
    key: '-',
};

/// A part of the screen that can hold focus and react to the remote.
///
/// A whole shelf or grid is one area that moves its own highlight. That keeps
/// focus predictable however long the list is and whatever has been scrolled away.
class RemoteArea extends StatefulWidget {
  const RemoteArea({
    super.key,
    required this.onPress,
    required this.child,
    this.onHold,
    this.focusNode,
    this.isAutofocused = false,
    this.canFocus = true,
    this.takesLetters = false,
    this.onFocusChange,
    this.onCharacter,
    this.onErase,
    this.onNumber,
    this.onTab,
    this.canBeginWithDash = true,
  });

  /// Returns whether the press was used. Unused presses go to the area around this one.
  final bool Function(RemotePress press) onPress;

  /// Called when select is held down, and for the menu key that some remotes and keyboards have. With this, select itself
  /// counts only once it is let go.
  final VoidCallback? onHold;
  final Widget child;
  final FocusNode? focusNode;
  final bool isAutofocused;
  final bool canFocus;

  /// Whether Space, K, J, L, M, plus and minus are keys for playing here. Only for what plays: in a list, some of those
  /// keys start what is highlighted.
  final bool takesLetters;

  /// Whether the highlight is to be seen here: this has the focus, and no fingers are in use. Called each time one of the
  /// two changes.
  final ValueChanged<bool>? onFocusChange;

  /// Typing on a real keyboard.
  final ValueChanged<String>? onCharacter;
  final VoidCallback? onErase;

  /// The digits of a remote, and the dash or point between them, which always comes as a dash.
  final ValueChanged<String>? onNumber;

  /// Goes on inside, for an area with several things that Tab stops at. Returns whether there was one more. Without this
  /// the area is one stop, however much there is in it.
  final bool Function(TabPress press)? onTab;

  /// At a desk the dash is also the key for quieter, and no number begins with one.
  final bool canBeginWithDash;

  @override
  State<RemoteArea> createState() => _RemoteAreaState();
}

class _RemoteAreaState extends State<RemoteArea> {
  /// Runs from when select goes down here until it is let go. Not every remote repeats a held key,
  /// so the time is what counts.
  Timer? _hold;

  late final Hands? _hands = Hands.of(context);
  late final void Function()? _stop;
  late bool _areFingers = _hands?.hasFinger ?? false;
  bool _hasFocus = false;

  @override
  void dispose() {
    _stop?.call();
    _hold?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _stop = _hands?.inUse.listen((hand) => _onHand(areFingers: hand == Hand.finger));
    // What takes the place of something with focus has it from the start, and is not told by itself.
    if (widget.focusNode?.hasFocus ?? false) {
      _hasFocus = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _tell() : null);
    }
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: widget.focusNode,
    autofocus: widget.isAutofocused,
    canRequestFocus: widget.canFocus,
    onFocusChange: _onFocusChange,
    onKeyEvent: (_, event) => _handle(event) ? KeyEventResult.handled : KeyEventResult.ignored,
    child: widget.child,
  );

  void _onFocusChange(bool hasFocus) {
    _hold?.cancel();
    _hasFocus = hasFocus;
    _tell();
  }

  void _onHand({required bool areFingers}) {
    if (areFingers != _areFingers) {
      _areFingers = areFingers;
      if (_hasFocus) {
        _tell();
      }
    }
  }

  void _tell() => widget.onFocusChange?.call(_hasFocus && !_areFingers);

  bool _handle(KeyEvent event) {
    if (event is! KeyUpEvent && isShortcut(event)) {
      return false;
    }

    final number = _numberOf(event);
    final isLetter = widget.takesLetters && DeskText.inUse == null && number == null;
    final key = _mirror(
      _keys[event.logicalKey] ??
          (event.character == null ? _keysTakenForCharacters[event.logicalKey] : null) ??
          (isLetter ? _letters[event.logicalKey] : null),
    );
    if (key == RemoteKey.select &&
        event is KeyDownEvent &&
        FrontScreen.notePress(context, isTyping: widget.onCharacter != null)) {
      return true;
    }

    if (key == RemoteKey.select && widget.onHold != null) {
      return _select(event);
    }

    if (event.logicalKey == LogicalKeyboardKey.contextMenu && widget.onHold != null) {
      if (event is KeyDownEvent) {
        widget.onHold!();
      }
      return true;
    }

    if (event is KeyUpEvent) {
      return false;
    }

    if (key != null) {
      return widget.onPress(RemotePress(key, isRepeat: event is KeyRepeatEvent));
    }

    if (event.logicalKey == LogicalKeyboardKey.backspace && widget.onErase != null) {
      widget.onErase!();
      return true;
    }

    if (number != null) {
      if (event is KeyDownEvent) {
        widget.onNumber!(number);
      }
      return true;
    }

    // Not every remote says which character its digits are.
    final character = _digits[event.logicalKey] ?? event.character;
    if (widget.onCharacter == null || character == null || character.isEmpty || character.codeUnitAt(0) < 0x20) {
      return false;
    }

    // Remotes repeat a key that is pressed a little too long, and a PIN would not show why it is wrong.
    if (event is KeyDownEvent) {
      widget.onCharacter!(character);
    }
    return true;
  }

  String? _numberOf(KeyEvent event) {
    final number = widget.onNumber == null ? null : _numbers[event.logicalKey];
    return number == '-' && !widget.canBeginWithDash ? null : number;
  }

  RemoteKey? _mirror(RemoteKey? key) {
    if (Directionality.of(context) == TextDirection.ltr) {
      return key;
    }

    return switch (key) {
      RemoteKey.left => RemoteKey.right,
      RemoteKey.right => RemoteKey.left,
      _ => key,
    };
  }

  bool _select(KeyEvent event) {
    if (event is KeyDownEvent) {
      _hold?.cancel();
      _hold = Timer(holdDelay, () => widget.onHold!());
    }
    if (event is KeyUpEvent && (_hold?.isActive ?? false)) {
      _hold!.cancel();
      return widget.onPress(const RemotePress(RemoteKey.select, isRepeat: false));
    }

    return true;
  }
}

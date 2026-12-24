import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/edges.dart';
import '../../components/option_menu.dart';
import '../../components/pressable.dart';
import '../../components/room.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/hands.dart';
import '../../input/remote.dart';
import '../../theme.dart';

/// Lends the arrows and OK of the remote in the hand to another device, until Back.
Future<void> openRemotePad(BuildContext context, RemotePlayer remote) => showPanel<void>(
  context,
  title: t('remote_pad'),
  builder: (_) => _RemotePad(remote: remote),
);

class _RemotePad extends StatefulWidget {
  const _RemotePad({required this.remote});

  final RemotePlayer remote;

  @override
  State<_RemotePad> createState() => _RemotePadState();
}

class _RemotePadState extends State<_RemotePad> {
  static const _flash = Duration(milliseconds: 200);
  static const _buttons = {
    RemoteKey.up: RemoteButton.up,
    RemoteKey.down: RemoteButton.down,
    RemoteKey.left: RemoteButton.left,
    RemoteKey.right: RemoteButton.right,
    RemoteKey.select: RemoteButton.select,
  };

  RemoteButton? _pressed;
  Timer? _end;
  bool _isSending = false;

  @override
  void dispose() {
    _end?.cancel();
    super.dispose();
  }

  bool _onPress(RemotePress press) {
    final button = _buttons[press.key];
    if (button == null) {
      return false;
    }

    // A held key sends faster than some devices answer, and they would go on after it was let go.
    if (!press.isRepeat || !_isSending) {
      unawaited(_send(button));
    }
    return true;
  }

  Future<void> _send(RemoteButton button) async {
    setState(() => _pressed = button);
    _end?.cancel();
    _end = Timer(_flash, () => setState(() => _pressed = null));
    _isSending = true;
    await widget.remote.press(button);
    _isSending = false;
  }

  void _goBackThere() => unawaited(_send(RemoteButton.back));

  @override
  Widget build(BuildContext context) => RemoteArea(
    isAutofocused: true,
    onPress: _onPress,
    onHold: _goBackThere,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            t('remote_pad_help', {'name': widget.remote.name}),
            style: TextStyles.body.copyWith(color: Palette.textMuted),
          ),
        ),
        SizedBox(height: Room.of(context).isLow ? 16 : 48),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              children: [
                _key(RemoteButton.up, AppIcons.arrowUp),
                Row(
                  children: [
                    _key(RemoteButton.left, AppIcons.arrowLeft),
                    _key(RemoteButton.select, AppIcons.check),
                    _key(RemoteButton.right, AppIcons.arrowRight),
                  ],
                ),
                _key(RemoteButton.down, AppIcons.arrowDown),
              ],
            ),
          ),
        ),
        SizedBox(height: WithinEdges.lowerOf(context)),
      ],
    ),
  );

  Widget _key(RemoteButton button, IconData icon) {
    final isPressed = button == _pressed;
    final key = Container(
      width: 84,
      height: 84,
      margin: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: isPressed ? Palette.focus : Palette.surfaceRaised,
        borderRadius: BorderRadius.circular(42),
      ),
      child: Icon(icon, size: 40, color: isPressed ? Palette.onFocus : Palette.text),
    );
    return Hands.of(context) == null
        ? key
        : Pressable(onPress: () => unawaited(_send(button)), onHold: _goBackThere, child: key);
  }
}

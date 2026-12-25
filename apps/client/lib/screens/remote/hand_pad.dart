import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/hand_button.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../theme.dart';

/// The arrows, OK, Back and Home of another device, where a thumb finds them. An arrow that is held goes on.
class HandPad extends StatefulWidget {
  const HandPad({super.key, required this.remote, required this.height});

  /// The least that five keys need, and the most that they are given.
  static const least = 3 * _smallest + 2 * _closest + 2 * _inset;
  static const most = 246.0;

  static const _smallest = 48.0;
  static const _largest = 68.0;
  static const _closest = 4.0;
  static const _inset = 4.0;

  final RemotePlayer remote;

  /// Between [least] and [most].
  final double height;

  static bool isFor(RemotePlayer remote) =>
      remote.can(GeneralCommandType.moveUp) && remote.can(GeneralCommandType.select);

  @override
  State<HandPad> createState() => _HandPadState();
}

class _HandPadState extends State<HandPad> {
  static const _repeatInterval = Duration(milliseconds: 200);
  static const _corner = 10.0;

  Timer? _repeat;
  bool _isSending = false;

  @override
  void dispose() {
    _repeat?.cancel();
    super.dispose();
  }

  Future<void> _send(RemoteButton button) async {
    _isSending = true;
    await widget.remote.press(button);
    _isSending = false;
  }

  /// Not faster than the device answers, or it would go on after the finger is gone.
  void _hold(RemoteButton button) {
    _repeat?.cancel();
    _repeat = Timer.periodic(_repeatInterval, (_) => _isSending ? null : unawaited(_send(button)));
  }

  void _letGo() => _repeat?.cancel();

  @override
  Widget build(BuildContext context) {
    final size = min(HandPad._largest, (widget.height - 2 * HandPad._inset - 2 * HandPad._closest) / 3);
    final gap = (widget.height - 2 * HandPad._inset - 3 * size) / 2;
    final side = min(size, 52.0);
    Widget key(RemoteButton button, IconData icon, String label, {Color ground = Palette.surfaceRaised}) =>
        _key(label, icon, size: size, ground: ground, button: button);
    return Container(
      width: double.infinity,
      height: widget.height,
      decoration: BoxDecoration(color: _ground, borderRadius: BorderRadius.circular(20)),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: gap,
              children: [
                key(RemoteButton.up, AppIcons.arrowUp, t('up')),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: gap,
                  children: [
                    key(RemoteButton.left, AppIcons.arrowLeft, t('left')),
                    key(RemoteButton.select, AppIcons.check, t('ok'), ground: _middle),
                    key(RemoteButton.right, AppIcons.arrowRight, t('right')),
                  ],
                ),
                key(RemoteButton.down, AppIcons.arrowDown, t('down')),
              ],
            ),
            if (widget.remote.can(GeneralCommandType.back))
              Positioned(
                left: _corner,
                bottom: _corner,
                child: _key(t('back'), AppIcons.back, size: side, button: RemoteButton.back),
              ),
            if (widget.remote.can(GeneralCommandType.goHome))
              Positioned(
                right: _corner,
                bottom: _corner,
                child: HandButton.tool(
                  HandTool(
                    icon: AppIcons.home,
                    label: t('remote_home'),
                    onPress: () => unawaited(widget.remote.open(Place.home)),
                  ),
                  size: side,
                  ground: Palette.surfaceRaised,
                  iconSize: side * _iconShare,
                ),
              ),
          ],
        ),
      ),
    );
  }

  static const _ground = Color(0xCC171C26);
  static const _middle = Color(0xFF39445A);
  static const _iconShare = 0.44;

  Widget _key(
    String label,
    IconData icon, {
    required double size,
    required RemoteButton button,
    Color ground = Palette.surfaceRaised,
  }) => Listener(
    onPointerUp: (_) => _letGo(),
    onPointerCancel: (_) => _letGo(),
    child: HandButton(
      label: label,
      size: size,
      ground: ground,
      onPress: () => unawaited(_send(button)),
      onHold: button == RemoteButton.select || button == RemoteButton.back ? null : () => _hold(button),
      child: Icon(icon, size: size * _iconShare, color: Palette.text),
    ),
  );
}

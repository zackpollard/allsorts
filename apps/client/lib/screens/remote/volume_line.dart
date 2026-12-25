import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/hand_button.dart';
import '../../components/line_mouse.dart';
import '../../components/observe.dart';
import '../../constants.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../theme.dart';

/// One step quieter there. Where it is muted, this ends that instead.
HandTool quieterTool(RemotePlayer remote) => (remote.playState.isMuted ?? false)
    ? HandTool(icon: AppIcons.muted, label: t('unmute'), onPress: () => unawaited(remote.toggleMute()))
    : HandTool(
        icon: AppIcons.quieter,
        label: t('volume_down'),
        onPress: () => unawaited(remote.changeVolume(-volumeStep)),
      );

/// One step louder there.
HandTool louderTool(RemotePlayer remote) =>
    HandTool(icon: AppIcons.volume, label: t('volume_up'), onPress: () => unawaited(remote.changeVolume(volumeStep)));

/// How loud another device is, to be pulled along. The signs at its ends are steps.
class VolumeLine extends StatefulWidget {
  const VolumeLine({super.key, required this.remote});

  final RemotePlayer remote;

  @override
  State<VolumeLine> createState() => _VolumeLineState();
}

class _VolumeLineState extends State<VolumeLine> {
  /// A finger moves faster than a device can be told.
  static const _between = Duration(milliseconds: 200);
  static const _height = 5.0;
  static const _knob = 16.0;

  /// Where the finger is. Null while there is none.
  int? _target;
  int? _sent;
  Timer? _rest;

  RemotePlayer get _remote => widget.remote;

  @override
  void dispose() {
    _rest?.cancel();
    super.dispose();
  }

  void _hold(LineSpot spot) {
    setState(() => _target = (spot.share * PlaybackVolume.highest).round());
    _rest ??= Timer(_between, () {
      _rest = null;
      _send();
    });
  }

  void _send() {
    final target = _target;
    if (target != null && target != _sent) {
      _sent = target;
      unawaited(_remote.setVolume(target));
    }
  }

  void _drop() {
    _send();
    _letGo();
  }

  /// The page can be gone before the finger is.
  void _letGo() {
    _rest?.cancel();
    _rest = null;
    _sent = null;
    if (mounted) {
      setState(() => _target = null);
    }
  }

  void _step(int by) => unawaited(_remote.changeVolume(by));

  @override
  Widget build(BuildContext context) => Observe(_remote.session, builder: (context, _) => _build());

  Widget _build() {
    final isMuted = _target == null && (_remote.playState.isMuted ?? false);
    final level = _target ?? _remote.volume;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Row(
        children: [
          _button(quieterTool(_remote)),
          Expanded(
            child: Semantics(
              container: true,
              slider: true,
              label: isMuted ? t('volume_muted') : t('volume_level', {'level': level}),
              onIncrease: () => _step(volumeStep),
              onDecrease: () => _step(-volumeStep),
              excludeSemantics: true,
              child: LineMouse(
                describe: (_, spot) =>
                    (share: spot.share, child: LineLabel('${(spot.share * PlaybackVolume.highest).round()}')),
                onHold: _hold,
                onDrop: _drop,
                onCancel: _letGo,
                child: _line((isMuted ? 0 : level) / PlaybackVolume.highest),
              ),
            ),
          ),
          _button(louderTool(_remote)),
        ],
      ),
    );
  }

  Widget _button(HandTool tool) => HandButton(
    label: tool.label,
    size: fingerRoom,
    onPress: tool.onPress,
    child: Icon(tool.icon, size: 24, color: Palette.textMuted),
  );

  Widget _line(double share) => SizedBox(
    height: 26,
    child: Stack(
      alignment: Alignment.center,
      children: [
        Container(
          height: _height,
          clipBehavior: Clip.hardEdge,
          decoration: BoxDecoration(color: const Color(0x4DFFFFFF), borderRadius: BorderRadius.circular(_height / 2)),
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: share,
            heightFactor: 1,
            child: const ColoredBox(color: Palette.text),
          ),
        ),
        Align(
          alignment: Alignment(share * 2 - 1, 0),
          child: Container(
            width: _knob,
            height: _knob,
            decoration: const BoxDecoration(color: Palette.text, shape: BoxShape.circle),
          ),
        ),
      ],
    ),
  );
}

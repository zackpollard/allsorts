import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../i18n.dart';
import '../icons.dart';
import '../scope.dart';
import '../theme.dart';
import 'observe.dart';
import 'pressable.dart';
import 'toasts.dart';

/// Why nothing is heard, however loud it is.
Toast newSilenceToast() => Toast(t('no_sound_output'), icon: AppIcons.muted, subject: 'volume');

/// Says how loud it is now.
void tellVolume(Services services, PlaybackVolume volume, {Duration duration = noticeDuration}) => services.toasts.show(
  services.platform.hasSoundOutput?.value ?? true
      ? Toast(
          volume.isMuted ? t('volume_muted') : t('volume_level', {'level': volume.level}),
          icon: volume.isMuted ? AppIcons.muted : AppIcons.volume,
          subject: 'volume',
          duration: duration,
        )
      : newSilenceToast(),
);

/// Turns the sound of what plays off or on, and says so.
void toggleMute(Services services, QueuePlayer player) {
  player.toggleMute();
  _showTurned(services, player);
}

/// Makes what plays louder, or quieter with less than none, and says how loud it is now.
void turnVolume(Services services, QueuePlayer player, {required int steps}) {
  player.setLevel(player.playback.volume.value.level + steps * volumeStep);
  _showTurned(services, player);
}

void _showTurned(Services services, QueuePlayer player) =>
    tellVolume(services, player.playback.volume.value, duration: signDuration);

IconData volumeIcon(PlaybackVolume volume) => volume.factor > 0 ? AppIcons.volume : AppIcons.muted;

/// A line for how loud this app plays. A press or a drag along it changes that.
class VolumeSlider extends StatelessWidget {
  const VolumeSlider({super.key, required this.player});

  static const _size = Size(96, 40);

  /// Around the knob at both ends.
  static const _inset = 10.0;

  final QueuePlayer player;

  void _drag(Offset place) {
    final share = (place.dx - _inset) / (_size.width - 2 * _inset);
    player.setLevel((share * PlaybackVolume.highest).round());
  }

  @override
  Widget build(BuildContext context) => Observe(
    player.playback.volume,
    builder: (context, volume) => Semantics(
      container: true,
      slider: true,
      label: t('volume'),
      value: t('percent', {'number': (volume.factor * PlaybackVolume.highest).round()}),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onHorizontalDragDown: (press) => _drag(press.localPosition),
          onHorizontalDragUpdate: (move) => _drag(move.localPosition),
          child: CustomPaint(size: _size, painter: _SliderPainter(volume.factor)),
        ),
      ),
    ),
  );
}

class _SliderPainter extends CustomPainter {
  const _SliderPainter(this.share);

  static const _thickness = 5.0;
  static const _knob = 7.0;

  final double share;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = VolumeSlider._inset;
    final middle = size.height / 2;
    final mark = inset + (size.width - 2 * inset) * share;
    void draw(double from, double to, Color color) => canvas.drawRRect(
      RRect.fromLTRBR(
        from,
        middle - _thickness / 2,
        to,
        middle + _thickness / 2,
        const Radius.circular(_thickness / 2),
      ),
      Paint()..color = color,
    );

    draw(inset, size.width - inset, const Color(0x4DFFFFFF));
    draw(inset, mark, Palette.text);
    canvas.drawCircle(Offset(mark, middle), _knob, Paint()..color = Palette.text);
  }

  @override
  bool shouldRepaint(_SliderPainter old) => old.share != share;
}

/// The same with a button that turns the sound off, for a page that has no line of buttons to put it in.
class VolumeControl extends StatelessWidget {
  const VolumeControl({super.key, required this.player});

  static const _signSize = 24.0;
  static const _signPadding = 8.0;
  static final width = _signSize + 2 * _signPadding + VolumeSlider._size.width;

  final QueuePlayer player;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Observe(
        player.playback.volume,
        builder: (context, volume) => Semantics(
          container: true,
          button: true,
          label: t(volume.isMuted ? 'unmute' : 'mute'),
          child: Pressable(
            onPress: player.toggleMute,
            child: Padding(
              padding: const EdgeInsets.all(_signPadding),
              child: Icon(volumeIcon(volume), size: _signSize, color: Palette.text),
            ),
          ),
        ),
      ),
      VolumeSlider(player: player),
    ],
  );
}

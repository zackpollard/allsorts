import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_tiles.dart';
import '../../components/hand_button.dart';
import '../../components/pressable.dart';
import '../../components/room.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../theme.dart';
import 'offer_view.dart';

/// An arrow that goes round how many seconds one gets back or on.
class SkipSign extends StatelessWidget {
  const SkipSign({super.key, required this.length, required this.isForward, this.size = 34, this.color = Palette.text});

  final Duration length;
  final bool isForward;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.center,
    children: [
      Transform.flip(
        flipX: isForward,
        child: Icon(AppIcons.replay, size: size, color: color),
      ),
      Padding(
        // The middle of the arrow, whose head stands out above it.
        padding: EdgeInsets.only(top: size * 0.22),
        child: Text(
          '${length.inSeconds}',
          style: TextStyles.label.copyWith(fontSize: size * 0.25, fontWeight: FontWeight.w700, height: 1, color: color),
          textScaler: TextScaler.noScaling,
        ),
      ),
    ],
  );
}

/// The one thing that is offered while a video plays, at the lower right of the picture. It is the only white button there.
class WhiteOffer extends StatelessWidget {
  const WhiteOffer({
    super.key,
    required this.icon,
    required this.label,
    this.note,
    required this.focusNode,
    required this.onAccept,
    this.onDismiss,
  });

  /// For what the player offers.
  factory WhiteOffer.of(
    Offer offer, {
    required FocusNode focusNode,
    required VoidCallback onAccept,
    required VoidCallback onDismiss,
  }) => switch (offer) {
    SkipOffer(:final segment) => WhiteOffer(
      icon: AppIcons.next,
      label: describeSkip(segment.type),
      focusNode: focusNode,
      onAccept: onAccept,
    ),
    NextOffer(:final item, :final secondsLeft) => WhiteOffer(
      icon: AppIcons.next,
      label: item.type == BaseItemKind.episode ? t('next_episode') : t('next'),
      note: secondsLeft == null ? null : t('up_next', {'time': formatClock(Duration(seconds: secondsLeft))}),
      focusNode: focusNode,
      onAccept: onAccept,
      onDismiss: onDismiss,
    ),
    SleepOffer(:final secondsLeft) => WhiteOffer(
      icon: AppIcons.sleep,
      label: t('sleep_more', {'count': sleepExtension.inMinutes}),
      note: t('sleep_ends', {'time': formatClock(Duration(seconds: secondsLeft))}),
      focusNode: focusNode,
      onAccept: onAccept,
      onDismiss: onDismiss,
    ),
  };

  /// With a gap above it, at the usual size of texts.
  static const height = BroadButton.height + 8;
  static const _dismissSize = 48.0;

  final IconData icon;
  final String label;

  /// Why now.
  final String? note;
  final FocusNode focusNode;
  final VoidCallback onAccept;

  /// Where it goes away only when someone says so.
  final VoidCallback? onDismiss;

  bool _onPress(RemotePress press) {
    if (press.key != RemoteKey.select || press.isRepeat) {
      return false;
    }

    onAccept();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final parts = [
      if (note case final String note)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(color: Palette.scrim, borderRadius: BorderRadius.circular(Sizes.radius)),
          child: Text(note, style: TextStyles.small.copyWith(color: Palette.text)),
        ),
      _buildButtons(),
    ];
    return Semantics(
      liveRegion: true,
      container: true,
      explicitChildNodes: true,
      // On a low page all of it is in one line, because what stands in the middle of that is close above.
      child: Room.of(context).isLow
          ? FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: parts),
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: 6,
              children: parts,
            ),
    );
  }

  Widget _buildButtons() => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 8,
    children: [
      if (onDismiss != null)
        HandButton.tool(
          HandTool(icon: AppIcons.close, label: t('hide'), onPress: onDismiss),
          size: _dismissSize,
          iconSize: 22,
          ground: Palette.scrim,
        ),
      Flexible(
        child: RemoteArea(
          focusNode: focusNode,
          onPress: _onPress,
          child: Pressable(
            onPress: onAccept,
            child: IntrinsicWidth(
              child: BroadButton(icon: Icon(icon), label: label, isFocused: true),
            ),
          ),
        ),
      ),
    ],
  );
}

/// Comes and goes softly. What is going cannot be pressed any more.
class Fading extends StatefulWidget {
  const Fading({super.key, required this.isShown, required this.child});

  final bool isShown;
  final Widget child;

  @override
  State<Fading> createState() => _FadingState();
}

class _FadingState extends State<Fading> with SingleTickerProviderStateMixin {
  late final _shown = AnimationController(vsync: this, duration: focusDuration, value: widget.isShown ? 1 : 0)
    ..addStatusListener((status) => status == AnimationStatus.dismissed ? setState(() {}) : null);

  @override
  void didUpdateWidget(Fading old) {
    super.didUpdateWidget(old);
    if (old.isShown != widget.isShown) {
      widget.isShown ? _shown.forward() : _shown.reverse();
    }
  }

  @override
  void dispose() {
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.isShown || _shown.value > 0
      ? IgnorePointer(
          ignoring: !widget.isShown,
          child: ExcludeSemantics(
            excluding: !widget.isShown,
            child: FadeTransition(opacity: _shown, child: widget.child),
          ),
        )
      : const SizedBox.shrink();
}

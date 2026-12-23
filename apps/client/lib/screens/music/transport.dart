import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/item_card.dart';
import '../../components/observe.dart';
import '../../components/pressable.dart';
import '../../components/spinner.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../input/remote.dart';
import '../../theme.dart';

/// Where the song is. Left and right move through it.
class SongTimeline extends StatefulWidget {
  const SongTimeline({super.key, required this.player, required this.focusNode, required this.onSelect});

  final QueuePlayer player;
  final FocusNode focusNode;
  final VoidCallback onSelect;

  @override
  State<SongTimeline> createState() => _SongTimelineState();
}

class _SongTimelineState extends State<SongTimeline> {
  bool _hasFocus = false;
  int _heldSeeks = 0;

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.left:
        _seek(press, -1);
      case RemoteKey.right:
        _seek(press, 1);
      case RemoteKey.select:
        if (!press.isRepeat) {
          widget.onSelect();
        }
      case _:
        return false;
    }
    return true;
  }

  /// Holding the key covers ground faster and faster.
  void _seek(RemotePress press, int direction) {
    _heldSeeks = press.isRepeat ? _heldSeeks + 1 : 0;
    final step = seekSteps[(_heldSeeks ~/ repeatsPerSeekStep).clamp(0, seekSteps.length - 1)];
    unawaited(widget.player.seekBy(step * direction));
  }

  @override
  Widget build(BuildContext context) {
    final playback = widget.player.playback;
    return RemoteArea(
      focusNode: widget.focusNode,
      onPress: _onPress,
      onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
      // Moves twice a second, and nothing else on the screen has to be drawn again for it.
      child: RepaintBoundary(
        child: Observe(
          playback.position,
          builder: (context, position) => Observe(
            playback.state,
            builder: (context, state) => _Line(position: position, duration: state.duration, isFocused: _hasFocus),
          ),
        ),
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.position, required this.duration, required this.isFocused});

  static const _knob = 18.0;

  final Duration position;
  final Duration duration;
  final bool isFocused;

  @override
  Widget build(BuildContext context) {
    final left = duration - position;
    final progress = duration == Duration.zero
        ? 0.0
        : (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
    final style = TextStyles.label.copyWith(
      color: isFocused ? Palette.text : Palette.textMuted,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Row(
      spacing: 18,
      children: [
        SizedBox(width: 74, child: Text(formatClock(position), style: style)),
        Expanded(
          child: SizedBox(
            height: _knob,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox(
                  width: double.infinity,
                  child: ProgressLine(progress: progress, height: isFocused ? 9 : 5),
                ),
                if (isFocused)
                  Align(
                    alignment: Alignment(progress * 2 - 1, 0),
                    child: Container(
                      width: _knob,
                      height: _knob,
                      decoration: const BoxDecoration(color: Palette.focus, shape: BoxShape.circle),
                    ),
                  ),
              ],
            ),
          ),
        ),
        SizedBox(
          width: 82,
          child: Text(
            duration == Duration.zero ? '' : '-${formatClock(left.isNegative ? Duration.zero : left)}',
            style: style,
            textAlign: TextAlign.right,
          ),
        ),
      ],
    );
  }
}

class TransportButton {
  const TransportButton({
    required this.label,
    required this.icon,
    required this.onSelect,
    this.isOn = false,
    this.isMain = false,
    this.isBusy = false,
    this.isFaint = false,
  });

  /// Shown under the button while the remote is on it.
  final String label;
  final IconData icon;
  final VoidCallback onSelect;
  final bool isOn;

  /// The big one in the middle, where the remote starts.
  final bool isMain;
  final bool isBusy;

  /// Has nothing to do right now, but keeps its place.
  final bool isFaint;
}

/// Round buttons side by side, as one stop for the remote.
class TransportRow extends StatefulWidget {
  const TransportRow({super.key, required this.buttons, required this.focusNode});

  final List<TransportButton> buttons;
  final FocusNode focusNode;

  @override
  State<TransportRow> createState() => _TransportRowState();
}

class _TransportRowState extends State<TransportRow> {
  late int _index = _mainIn(widget);
  bool _hasFocus = false;

  static int _mainIn(TransportRow row) => row.buttons.indexWhere((button) => button.isMain);

  /// An audiobook after a song has fewer buttons.
  @override
  void didUpdateWidget(TransportRow old) {
    super.didUpdateWidget(old);
    _index = (_index + _mainIn(widget) - _mainIn(old)).clamp(0, widget.buttons.length - 1);
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.left:
        _highlight(_index - 1);
      case RemoteKey.right:
        _highlight(_index + 1);
      case RemoteKey.select:
        if (!press.isRepeat) {
          widget.buttons[_index].onSelect();
        }
      case _:
        return false;
    }
    return true;
  }

  void _highlight(int index) => setState(() => _index = index.clamp(0, widget.buttons.length - 1));

  @override
  Widget build(BuildContext context) => RemoteArea(
    focusNode: widget.focusNode,
    isAutofocused: true,
    onPress: _onPress,
    onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: 14,
      children: [
        for (final (index, button) in widget.buttons.indexed)
          Pressable(
            onHighlight: ({required isPointed}) => index == _index ? null : _highlight(index),
            onPress: button.onSelect,
            child: _RoundButton(button: button, isFocused: _hasFocus && index == _index),
          ),
      ],
    ),
  );
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.button, required this.isFocused});

  final TransportButton button;
  final bool isFocused;

  static const _mainSize = 72.0;
  static const _size = 54.0;

  /// Longer than the button is wide, so it runs out over both sides.
  static const _labelWidth = 320.0;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: button.isOn,
    enabled: !button.isFaint,
    label: button.label,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        SizedBox(
          height: _mainSize,
          child: Center(child: _buildCircle()),
        ),
        SizedBox(
          width: button.isMain ? _mainSize : _size,
          height: 20,
          child: isFocused
              ? OverflowBox(
                  maxWidth: _labelWidth,
                  child: Text(
                    button.label,
                    style: TextStyles.small.copyWith(color: Palette.text),
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                )
              : null,
        ),
      ],
    ),
  );

  Widget _buildCircle() {
    final size = button.isMain ? _mainSize : _size;
    final color = isFocused ? Palette.onFocus : (button.isOn ? Palette.accent : Palette.text);
    return SizedBox.square(
      dimension: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: isFocused ? Palette.focus : (button.isMain ? const Color(0x33FFFFFF) : Palette.clear),
              shape: BoxShape.circle,
            ),
            child: Icon(
              button.icon,
              size: button.isMain ? 40 : 27,
              color: button.isFaint ? color.withValues(alpha: 0.35) : color,
            ),
          ),
          if (button.isBusy) Spinner(size: size),
        ],
      ),
    );
  }
}

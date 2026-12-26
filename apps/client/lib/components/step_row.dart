import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../icons.dart';
import '../input/hands.dart';
import '../input/remote.dart';
import '../theme.dart';
import 'pressable.dart';
import 'room.dart';
import 'room_text.dart';

/// Something that is set step by step: left and right on a remote or a keyboard, and arrows to click or tap. Select, or a
/// tap beside the arrows, opens all there is to choose from.
class StepRow extends StatefulWidget {
  const StepRow({
    super.key,
    required this.focusNode,
    this.isAutofocused = false,
    required this.label,
    required this.valueAt,
    required this.about,
    required this.onStep,
    required this.onOpen,
    this.onNumber,
  });

  final FocusNode focusNode;
  final bool isAutofocused;
  final String label;

  /// What it is with so many steps more, or less, and with none as it is now. Null beyond its ends.
  final String? Function(int steps) valueAt;

  /// What that means, below both. Where there is little room it is only read aloud.
  final String about;

  /// Called with how many steps it goes on, or back where that is negative. That can lead beyond its ends.
  final ValueChanged<int> onStep;
  final VoidCallback onOpen;

  /// See [RemoteArea.onNumber].
  final ValueChanged<String>? onNumber;

  @override
  State<StepRow> createState() => _StepRowState();
}

class _StepRowState extends State<StepRow> {
  /// How many steps a held key takes at once, the longer the more.
  static const _strides = [1, 2, 4];

  bool _hasFocus = false;
  int _held = 0;

  void _step(int by) {
    if (widget.valueAt(by.sign) != null) {
      widget.onStep(by);
    }
  }

  bool _onPress(RemotePress press) {
    _held = press.isRepeat ? _held + 1 : 0;
    final stride = _strides[(_held ~/ repeatsPerStride).clamp(0, _strides.length - 1)];
    switch (press.key) {
      case RemoteKey.left:
        _step(-stride);
      case RemoteKey.right:
        _step(stride);
      case RemoteKey.select:
        if (!press.isRepeat) {
          widget.onOpen();
        }
      case _:
        return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final StepRow(:label, :about, :valueAt) = widget;
    final (value, less, more) = (valueAt(0)!, valueAt(-1), valueAt(1));
    return RemoteArea(
      focusNode: widget.focusNode,
      isAutofocused: widget.isAutofocused,
      onPress: _onPress,
      onNumber: widget.onNumber,
      canBeginWithDash: false,
      onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
      child: Semantics(
        button: true,
        label: '$label, $about',
        value: value,
        decreasedValue: less,
        increasedValue: more,
        onTap: widget.onOpen,
        onDecrease: less == null ? null : () => _step(-1),
        onIncrease: more == null ? null : () => _step(1),
        excludeSemantics: true,
        child: Pressable(
          // There is nothing else in it to go to.
          onHighlight: ({required isPointed}) {},
          onPress: widget.onOpen,
          child: _build(context, value, hasLess: less != null, hasMore: more != null),
        ),
      ),
    );
  }

  Widget _build(BuildContext context, String value, {required bool hasLess, required bool hasMore}) {
    final StepRow(:label, :about) = widget;
    final isLarge = RoomText.isLarge(context);
    final color = _hasFocus ? Palette.onFocus : Palette.text;
    final name = Text(label, style: TextStyles.label.copyWith(color: color));
    final steps = Row(
      children: [
        _Arrow(isMore: false, color: color, onPress: hasLess ? () => _step(-1) : null),
        Expanded(
          child: Text(
            value,
            style: TextStyles.label.copyWith(color: color),
            textAlign: TextAlign.center,
          ),
        ),
        _Arrow(isMore: true, color: color, onPress: hasMore ? () => _step(1) : null),
      ],
    );
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2),
      padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 6, 8),
      decoration: BoxDecoration(
        color: _hasFocus ? Palette.focus : Palette.clear,
        borderRadius: BorderRadius.circular(Sizes.radius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isLarge) ...[
            name,
            steps,
          ] else
            Row(
              children: [
                Expanded(flex: 2, child: name),
                Expanded(flex: 3, child: steps),
              ],
            ),
          if (!isLarge && !Room.of(context).isLow)
            Text(about, style: TextStyles.small.copyWith(color: _hasFocus ? Palette.surfaceRaised : Palette.textMuted)),
        ],
      ),
    );
  }
}

/// Keeps its place where there is nothing more to go to.
class _Arrow extends StatelessWidget {
  const _Arrow({required this.isMore, required this.color, required this.onPress});

  static const _size = 26.0;

  /// For a finger that is as large as this at least.
  static const _touched = 44.0;

  final bool isMore;
  final Color color;
  final VoidCallback? onPress;

  @override
  Widget build(BuildContext context) {
    final side = Hands.canTouch(context) ? _touched : _size + 8;
    if (onPress == null) {
      return SizedBox.square(dimension: side);
    }

    final isRight = isMore == (Directionality.of(context) == TextDirection.ltr);
    return Pressable(
      onPress: onPress,
      child: SizedBox.square(
        dimension: side,
        child: Icon(isRight ? AppIcons.arrowRight : AppIcons.arrowLeft, size: _size, color: color),
      ),
    );
  }
}

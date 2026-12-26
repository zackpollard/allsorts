import 'package:flutter/widgets.dart';

import '../input/hands.dart';
import '../input/remote.dart';
import '../theme.dart';
import 'button_row.dart';
import 'markable.dart';
import 'pressable.dart';
import 'room.dart';
import 'sheet.dart';

/// Says why there is nothing to see, with at most one thing to do about it. The area around it takes the presses. For
/// those who press on the screen there can be [other] things.
class MessagePanel extends StatelessWidget {
  const MessagePanel({super.key, required this.message, this.icon, this.action, this.other, this.isFocused = false});

  final String message;
  final IconData? icon;

  /// What select does here.
  final String? action;
  final RowAction? other;
  final bool isFocused;

  static void _select(BuildContext context) => context.findAncestorWidgetOfExactType<RemoteArea>()?.onPress(
    const RemotePress(RemoteKey.select, isRepeat: false),
  );

  @override
  Widget build(BuildContext context) => InMiddle(
    child: Padding(
      padding: Room.marginsOf(context),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 20,
        children: [
          if (icon != null) Icon(icon, size: 52, color: Palette.textMuted),
          // With nothing to do here, the message itself shows whether the remote is on it.
          Markable(
            child: Text(
              message,
              style: isFocused || action != null
                  ? TextStyles.heading
                  : TextStyles.heading.copyWith(color: Palette.textMuted),
              textAlign: TextAlign.center,
            ),
          ),
          if (action case final String action)
            _button(context, action, () => _select(context), isLit: isFocused && !Hands.areFingers(context)),
          if (other case RowAction(:final label, :final onSelect) when Hands.of(context) != null)
            _button(context, label, onSelect),
        ],
      ),
    ),
  );

  Widget _button(BuildContext context, String action, VoidCallback onPress, {bool isLit = false}) {
    final button = Semantics(
      button: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
        decoration: BoxDecoration(
          color: isLit ? Palette.focus : Palette.surfaceRaised,
          borderRadius: BorderRadius.circular(Sizes.radius),
        ),
        child: Text(action, style: TextStyles.label.copyWith(color: isLit ? Palette.onFocus : Palette.text)),
      ),
    );
    return Hands.of(context) == null ? button : Pressable(onPress: onPress, child: button);
  }
}

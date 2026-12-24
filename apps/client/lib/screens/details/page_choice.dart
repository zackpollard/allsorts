import 'package:flutter/widgets.dart';

import '../../components/button_row.dart';
import '../../components/room.dart';
import '../../components/room_text.dart';
import '../../components/single_stop.dart';
import '../../icons.dart';
import '../../theme.dart';

/// Something to settle before playing, such as the audio, and what is in force.
class PageChoice {
  const PageChoice({required this.name, required this.value, required this.icon, required this.onSelect});

  final String name;
  final String value;
  final IconData icon;

  /// Opens the menu of what else there is.
  final VoidCallback onSelect;

  /// In a line with the others. What is in force is worth more there than what it is about: that is on its icon.
  RowAction get button => RowAction(id: name, label: '$name: $value', word: value, icon: icon, onSelect: onSelect);
}

/// One of them in a line of its own, where there is no room for all of them beside each other.
class ChoiceLine extends StatelessWidget {
  const ChoiceLine({super.key, required this.choice, required this.nameWidth, required this.focusNode});

  static const _least = 48.0;
  static const _iconSize = 22.0;
  static const _gap = 14.0;
  static const _valueLines = 2;

  /// Of the page, for the names. If they need more, the value goes below them.
  static const _mostForNames = 0.36;

  /// How wide the names of all [choices] are, so that their values begin below each other. Null when they leave no room
  /// for those.
  static double? widthOfNames(List<PageChoice> choices, BuildContext context) {
    final widest = [
      for (final choice in choices) measureText(choice.name, TextStyles.label, context, (text) => text.width),
    ].fold(0.0, (widest, width) => width > widest ? width : widest);
    return widest > MediaQuery.sizeOf(context).width * _mostForNames ? null : widest;
  }

  final PageChoice choice;

  /// See [widthOfNames].
  final double? nameWidth;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: '${choice.name}: ${choice.value}',
    excludeSemantics: true,
    onTap: choice.onSelect,
    child: SingleStop(
      focusNode: focusNode,
      onSelect: choice.onSelect,
      builder: (context, {required isFocused}) {
        final quiet = isFocused ? Palette.surfaceRaised : Palette.textMuted;
        final name = Text(choice.name, style: TextStyles.label.copyWith(color: quiet));
        final value = Text(
          choice.value,
          style: TextStyles.label.copyWith(color: isFocused ? Palette.onFocus : Palette.text),
          maxLines: _valueLines,
          overflow: TextOverflow.ellipsis,
        );
        return Container(
          constraints: const BoxConstraints(minHeight: _least),
          padding: Room.marginsOf(context).copyWith(top: 4, bottom: 4),
          color: isFocused ? Palette.focus : Palette.clear,
          child: Row(
            spacing: _gap,
            children: [
              Icon(choice.icon, size: _iconSize, color: quiet),
              if (nameWidth case final double width) ...[
                SizedBox(width: width + _gap, child: name),
                Expanded(child: value),
              ] else
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [name, value]),
                ),
              Icon(AppIcons.onward, size: 20, color: quiet),
            ],
          ),
        );
      },
    ),
  );
}

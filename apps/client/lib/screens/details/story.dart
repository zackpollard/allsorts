import 'package:flutter/widgets.dart';

import '../../components/pressable.dart';
import '../../i18n.dart';
import '../../input/remote.dart';
import '../../theme.dart';

/// The start of a longer text. Select opens the rest.
class Story extends StatefulWidget {
  const Story({
    super.key,
    required this.text,
    required this.lineCount,
    required this.onSelect,
    required this.focusNode,
  });

  /// Room around the text for the highlight. Whatever is above lines up with it.
  static const inset = 14.0;
  static const _space = 8.0;

  /// What it takes at most.
  static double heightFor(BuildContext context, int lineCount) =>
      (MediaQuery.textScalerOf(context).scale(TextStyles.body.fontSize!) * TextStyles.body.height! * lineCount)
          .ceilToDouble() +
      2 * _space;

  final String? text;
  final int lineCount;
  final VoidCallback onSelect;
  final FocusNode focusNode;

  @override
  State<Story> createState() => _StoryState();
}

class _StoryState extends State<Story> {
  bool _hasFocus = false;

  bool _onPress(RemotePress press) {
    if (press.key != RemoteKey.select) {
      return false;
    }

    if (!press.isRepeat) {
      widget.onSelect();
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.text ?? '';
    return RemoteArea(
      focusNode: widget.focusNode,
      onPress: _onPress,
      onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
      child: Pressable(
        // There is nothing else here to go to.
        onHighlight: ({required isPointed}) {},
        onPress: widget.onSelect,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: Story.inset, vertical: Story._space),
          decoration: BoxDecoration(
            color: _hasFocus ? Palette.surfaceRaised : Palette.clear,
            borderRadius: BorderRadius.circular(Sizes.radius),
          ),
          child: Text(
            text.isEmpty ? t('about_more') : text,
            style: text.isEmpty ? TextStyles.body.copyWith(color: Palette.textMuted) : TextStyles.body,
            maxLines: widget.lineCount,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/widgets.dart';

import '../../components/single_stop.dart';
import '../../i18n.dart';
import '../../theme.dart';

/// The start of a longer text. Select opens the rest.
class Story extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final text = this.text ?? '';
    // Pressing what is around it does not open it.
    return Semantics(
      container: true,
      button: true,
      child: SingleStop(
        focusNode: focusNode,
        onSelect: onSelect,
        builder: (_, {required isFocused}) => Container(
          padding: const EdgeInsets.symmetric(horizontal: inset, vertical: _space),
          decoration: BoxDecoration(
            color: isFocused ? Palette.surfaceRaised : Palette.clear,
            borderRadius: BorderRadius.circular(Sizes.radius),
          ),
          child: Text(
            text.isEmpty ? t('about_more') : text,
            style: text.isEmpty ? TextStyles.body.copyWith(color: Palette.textMuted) : TextStyles.body,
            maxLines: lineCount,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/widgets.dart';

import '../theme.dart';
import 'focus_frame.dart';

/// A picture with a name under it, as every row and grid shows its things.
class PictureCard extends StatelessWidget {
  const PictureCard({
    super.key,
    required this.size,
    required this.picture,
    required this.title,
    required this.isFocused,
    this.detail,
    this.hasTitle = true,
  });

  static const labelHeight = 54.0;

  /// Of the picture alone.
  final Size size;
  final Widget picture;
  final String title;
  final String? detail;

  /// Whether [title] and [detail] are to be seen, and not only heard.
  final bool hasTitle;
  final bool isFocused;

  @override
  Widget build(BuildContext context) => Semantics(
    label: title,
    selected: isFocused,
    child: SizedBox(
      width: size.width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FocusFrame(
            isFocused: isFocused,
            child: SizedBox.fromSize(
              size: size,
              child: ClipRRect(borderRadius: BorderRadius.circular(Sizes.radius), child: picture),
            ),
          ),
          if (hasTitle) ..._text(),
        ],
      ),
    ),
  );

  List<Widget> _text() => [
    const SizedBox(height: 12),
    Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyles.small.copyWith(color: isFocused ? Palette.text : Palette.textMuted),
    ),
    if (detail case final String detail)
      Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyles.small.copyWith(fontSize: 13)),
  ];
}

import 'package:flutter/widgets.dart';

import '../theme.dart';
import 'focus_frame.dart';
import 'running_text.dart';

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
    this.isRound = false,
  });

  static const labelHeight = 54.0;

  /// Of the picture alone.
  final Size size;
  final Widget picture;
  final String title;
  final String? detail;

  /// Whether [title] and [detail] are to be seen, and not only heard.
  final bool hasTitle;

  /// Cuts the picture to a circle, with the name in the middle below.
  final bool isRound;
  final bool isFocused;

  double get _radius => isRound ? size.width / 2 : Sizes.radius;

  @override
  Widget build(BuildContext context) => Semantics(
    label: title,
    selected: isFocused,
    child: SizedBox(
      width: size.width,
      child: Column(
        crossAxisAlignment: isRound ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          FocusFrame(
            isFocused: isFocused,
            radius: _radius,
            child: SizedBox.fromSize(
              size: size,
              child: ClipRRect(borderRadius: BorderRadius.circular(_radius), child: picture),
            ),
          ),
          if (hasTitle) ..._text(),
        ],
      ),
    ),
  );

  List<Widget> _text() => [
    const SizedBox(height: 12),
    _line(title, TextStyles.small.copyWith(color: isFocused ? Palette.text : Palette.textMuted)),
    if (detail case final String detail) _line(detail, TextStyles.small.copyWith(fontSize: 13)),
  ];

  Widget _line(String text, TextStyle style) => isFocused
      ? RunningText(text, style: style)
      : Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
}

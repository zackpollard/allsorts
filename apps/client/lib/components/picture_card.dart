import 'package:flutter/widgets.dart';

import '../input/hands.dart';
import '../theme.dart';
import 'focus_frame.dart';
import 'play_picture.dart';
import 'room_text.dart';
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
    this.onPlay,
    this.hasTitle = true,
    this.isRound = false,
  });

  /// What the names below it take.
  static double labelHeightOf(BuildContext context) => 54 * RoomText.growthOf(context);

  /// Of the picture alone.
  final Size size;
  final Widget picture;
  final String title;
  final String? detail;

  /// For a card whose picture plays at once, while the rest of it opens a page.
  final VoidCallback? onPlay;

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
              child: ClipRRect(
                borderRadius: BorderRadius.circular(_radius),
                child: onPlay == null ? picture : PlayPicture(name: title, onPlay: onPlay!, child: picture),
              ),
            ),
          ),
          if (hasTitle) ..._text(isBright: isFocused || Hands.areFingers(context)),
        ],
      ),
    ),
  );

  List<Widget> _text({required bool isBright}) => [
    const SizedBox(height: 12),
    ExcludeSemantics(
      child: TextLine(
        title,
        style: TextStyles.small.copyWith(color: isBright ? Palette.text : Palette.textMuted),
        isFocused: isFocused,
      ),
    ),
    if (detail case final String detail)
      TextLine(detail, style: TextStyles.small.copyWith(fontSize: 13), isFocused: isFocused),
  ];
}

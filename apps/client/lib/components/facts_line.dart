import 'package:flutter/widgets.dart';

import '../format.dart';
import '../icons.dart';
import '../theme.dart';

/// The facts under a title in one line. Stars are drawn, because the font has none.
class FactsLine extends StatelessWidget {
  const FactsLine({super.key, required this.facts, this.style, this.isWrapping = false});

  /// Keeps what is before and after it together.
  static const _solidSpace = '\u00a0';

  static const _star = WidgetSpan(
    alignment: PlaceholderAlignment.middle,
    child: Padding(
      padding: EdgeInsetsDirectional.only(end: 4),
      child: Icon(AppIcons.star, size: 18, color: Palette.accent),
    ),
  );

  final List<ShortFact> facts;
  final TextStyle? style;

  /// Whether what does not fit goes on in another line. No fact is ever taken apart.
  final bool isWrapping;

  @override
  Widget build(BuildContext context) {
    final style = this.style ?? TextStyles.small.copyWith(fontSize: 17);
    return Text.rich(
      TextSpan(
        children: [
          for (final (index, fact) in facts.indexed) ...[
            if (index > 0) const TextSpan(text: '     '),
            if (isWrapping && fact.isRating)
              _rating(fact.text, style)
            else ...[
              if (fact.isRating) _star,
              TextSpan(text: isWrapping ? fact.text.replaceAll(' ', _solidSpace) : fact.text),
            ],
          ],
        ],
      ),
      style: style,
      // Dots at the end would keep it to one line.
      maxLines: isWrapping ? null : 1,
      overflow: isWrapping ? TextOverflow.clip : TextOverflow.ellipsis,
    );
  }

  /// The star as a part of what comes after it. A line may end after any picture in it, whatever follows.
  static WidgetSpan _rating(String text, TextStyle style) => WidgetSpan(
    alignment: PlaceholderAlignment.baseline,
    baseline: TextBaseline.alphabetic,
    child: Text.rich(
      TextSpan(
        children: [
          _star,
          TextSpan(text: text),
        ],
      ),
      style: style,
      softWrap: false,
      // What is around it makes it larger already.
      textScaler: TextScaler.noScaling,
    ),
  );
}

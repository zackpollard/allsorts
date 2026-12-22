import 'package:flutter/widgets.dart';

import '../format.dart';
import '../icons.dart';
import '../theme.dart';

/// The facts under a title in one line. Stars are drawn, because the font has none.
class FactsLine extends StatelessWidget {
  const FactsLine({super.key, required this.facts, this.style});

  static const _star = WidgetSpan(
    alignment: PlaceholderAlignment.middle,
    child: Padding(
      padding: EdgeInsetsDirectional.only(end: 4),
      child: Icon(AppIcons.star, size: 18, color: Palette.accent),
    ),
  );

  final List<ShortFact> facts;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        for (final (index, fact) in facts.indexed) ...[
          if (index > 0) const TextSpan(text: '     '),
          if (fact.isRating) _star,
          TextSpan(text: fact.text),
        ],
      ],
    ),
    style: style ?? TextStyles.small.copyWith(fontSize: 17),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
  );
}

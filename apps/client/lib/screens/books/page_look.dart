import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../theme.dart';

/// The page itself, the text on it, and what matters less.
typedef PagePaints = ({Color paper, Color ink, Color quiet});

/// Easy on the eyes in a dark room and in a bright one.
PagePaints paintsOf(PageColours colours) => switch (colours) {
  PageColours.dark => (paper: Palette.black, ink: const Color(0xFFD8DADC), quiet: const Color(0xFF80858D)),
  PageColours.sepia => (paper: const Color(0xFFE8DBC2), ink: const Color(0xFF3A2E21), quiet: const Color(0xFF857560)),
  PageColours.light => (paper: const Color(0xFFF1F0EB), ink: const Color(0xFF1B1B1D), quiet: const Color(0xFF75757A)),
};

/// How pages of text look: what someone likes, on a screen of this size.
class PageLook {
  PageLook(BookPreferences preferences, {required this.screen, required this.around})
    : fontSize = _fontSizes[preferences.textSize.value]!,
      columns = preferences.columns,
      paints = paintsOf(preferences.colours.value);

  static const _fontSizes = {
    TextSize.small: 20.0,
    TextSize.medium: 24.0,
    TextSize.large: 28.0,
    TextSize.larger: 33.0,
    TextSize.largest: 40.0,
  };
  static const _top = 50.0;
  static const _bottom = 62.0;
  static const _side = 84.0;
  static const _middle = 80.0;
  static const _lineHeight = 1.5;
  static const _headingLineHeight = 1.25;
  static const _headings = [1.7, 1.4, 1.2, 1.1, 1.0, 1.0];

  /// Longer lines make the eye lose its place on the way back. In widths of a letter that is as wide as high.
  static const _longestLine = 34;

  /// Deeper lists and quotes would leave no room for their text.
  static const _deepestIndent = 4;

  /// Books give the sizes of their pictures for text this large.
  static const _pictureFontSize = 16;

  final Size screen;

  /// The style of what is around the pages, which has the typeface.
  final TextStyle around;
  final double fontSize;
  final int columns;
  final PagePaints paints;

  double get lineHeight => fontSize * _lineHeight;

  double get paragraphGap => lineHeight * 0.45;

  /// A heading takes at least two lines of its text along.
  double get roomAfterHeading => paragraphGap + lineHeight * 2;

  double get pictureScale => fontSize / _pictureFontSize;

  /// Everything between the edges of the page.
  Rect get pageArea => Rect.fromLTRB(_side, _top, screen.width - _side, screen.height - _bottom);

  Size get columnSize {
    final room = (pageArea.width - _middle * (columns - 1)) / columns;
    return Size(min(room, fontSize * _longestLine), pageArea.height);
  }

  Rect getColumn(int index, {required bool isRightToLeft}) {
    final size = columnSize;
    final taken = size.width * columns + _middle * (columns - 1);
    final place = isRightToLeft ? columns - 1 - index : index;
    final left = pageArea.center.dx - taken / 2 + place * (size.width + _middle);
    return Offset(left, _top) & size;
  }

  TextStyle styleOf(TextBlock block) => around
      .merge(TextStyles.body)
      .copyWith(
        color: paints.ink,
        fontSize: fontSize * _headingScale(block),
        height: block.heading > 0 ? _headingLineHeight : _lineHeight,
        fontWeight: block.heading > 0 ? FontWeight.w700 : null,
      );

  double lineHeightOf(TextBlock block) =>
      fontSize * _headingScale(block) * (block.heading > 0 ? _headingLineHeight : _lineHeight);

  double gapBefore(TextBlock block) => block.heading > 0 ? lineHeight : paragraphGap;

  double indentOf(TextBlock block) => min(block.indent, _deepestIndent) * fontSize * 1.3;

  double _headingScale(TextBlock block) => block.heading == 0 ? 1 : _headings[block.heading - 1];
}

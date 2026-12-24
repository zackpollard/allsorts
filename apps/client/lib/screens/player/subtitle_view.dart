import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/observe.dart';
import '../../components/room_text.dart';
import '../../components/tv_canvas.dart';
import '../../theme.dart';

/// Draws subtitles the way this person likes them, over the whole canvas. They belong to the picture: on a canvas with
/// more room than that of a TV they are as large as on one.
class SubtitleView extends StatelessWidget {
  const SubtitleView({
    super.key,
    required this.text,
    required this.preferences,
    this.insets = EdgeInsets.zero,
    this.isSmallerWithPicture = false,
  });

  /// Room between the words and the edge of the screen.
  static const _margin = 46.0;

  /// Of the width, so that lines break at the same words on a canvas of any size.
  static const _sides = 0.156;
  static const _sidesBesideMenu = 40.0;

  /// The width of all lines on a TV, which they keep on a smaller picture as far as it has that.
  static const _line = 1280 * (1 - 2 * _sides);
  static const _leastSides = 16.0;

  /// A picture of half the width in the hand is no longer half as far away, so words shrink less than that.
  static const _shrinking = 0.6;

  final SubtitleText text;
  final PersonPreferences preferences;

  /// Room taken by whatever else is at the bottom, and by a menu at the side.
  final EdgeInsets insets;

  /// Whether they go by the size of the picture also where that is smaller than a TV, as in the hand. Elsewhere they are
  /// never smaller than there.
  final bool isSmallerWithPicture;

  double _scaleOn(Size canvas, BuildContext context) {
    final wide = min(canvas.width, canvas.height * Sizes.canvas.aspectRatio) / Sizes.canvas.width;
    return isSmallerWithPicture && wide < 1 ? pow(wide, _shrinking).toDouble() : TvCanvas.growth(context);
  }

  @override
  Widget build(BuildContext context) => ObserveAll(
    [
      preferences.subtitleSize,
      preferences.subtitleHeight,
      preferences.isSubtitleBold,
      preferences.subtitleColor,
      preferences.subtitleBackground,
      preferences.subtitleEdge,
    ],
    builder: (context) {
      final style = subtitleStyle(preferences);
      final background = preferences.subtitleBackground.value;
      final hasColors = preferences.subtitleColor.value == SubtitleColor.original;
      final canvas = MediaQuery.sizeOf(context);
      final scale = _scaleOn(canvas, context);
      final sides = switch (canvas.width / scale) {
        _ when insets.horizontal > 0 => _sidesBesideMenu,
        final wide when scale < 1 => max(_leastSides, (wide - _line) / 2),
        final wide => _sides * wide,
      };
      final taken = insets / scale;
      final lines = Padding(
        padding: EdgeInsets.fromLTRB(taken.left + sides, _margin, taken.right + sides, max(taken.bottom, _margin)),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (text.top.isNotEmpty)
              Align(
                alignment: Alignment.topCenter,
                child: _Words(text.top, style: style, background: background, hasColors: hasColors),
              ),
            // Where there is no room for all lines, as in a low window, they take that of the margin.
            OverflowBox(
              alignment: Alignment(0, 1 - preferences.subtitleHeight.value / 50),
              minWidth: 0,
              minHeight: 0,
              maxHeight: double.infinity,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  if (text.second.isNotEmpty)
                    _Words(
                      text.second,
                      style: style.copyWith(color: Palette.textMuted, fontSize: style.fontSize! * _secondSize),
                      background: background,
                    ),
                  if (text.main.isNotEmpty)
                    _Words(text.main, style: style, background: background, hasColors: hasColors),
                ],
              ),
            ),
          ],
        ),
      );
      final fitted = FittedBox(
        child: SizedBox.fromSize(size: canvas / scale, child: lines),
      );
      return isSmallerWithPicture
          ? MediaQuery(
              // They are no text of the page. Whoever has large texts there wants them here as well.
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(RoomText.growthOf(context))),
              child: fitted,
            )
          : fitted;
    },
  );
}

/// The other language is there to look at when needed, so it stays in the background.
const _secondSize = 0.85;

class _Words extends StatelessWidget {
  const _Words(this.words, {required this.style, required this.background, this.hasColors = false});

  static const _colors = {
    SubtitleBackground.none: Palette.clear,
    SubtitleBackground.shaded: Color(0x99000000),
    SubtitleBackground.solid: Color(0xFF000000),
  };

  static const _darkest = 0.2;

  /// Hebrew, Arabic and the scripts related to them.
  static final _rightToLeft = RegExp('[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF]');

  final SubtitleWords words;
  final TextStyle style;
  final SubtitleBackground background;

  /// Whether the colours of the file are kept.
  final bool hasColors;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
    decoration: BoxDecoration(color: _colors[background], borderRadius: BorderRadius.circular(4)),
    child: Text.rich(
      TextSpan(
        children: [for (final run in words.runs) TextSpan(text: run.text, style: _styleOf(run.style))],
      ),
      style: style,
      textAlign: TextAlign.center,
      textDirection: _rightToLeft.hasMatch(words.text) ? TextDirection.rtl : TextDirection.ltr,
    ),
  );

  TextStyle _styleOf(SubtitleStyle file) => TextStyle(
    fontStyle: file.isItalic ? FontStyle.italic : null,
    fontWeight: file.isBold ? FontWeight.w700 : null,
    color: hasColors && file.color != null ? _lighten(Color(0xFF000000 | file.color!)) : null,
  );

  /// Blue and black tell speakers apart as well, but could not be read over a dark picture.
  static Color _lighten(Color color) => color.computeLuminance() < _darkest ? Color.lerp(color, _white, 0.5)! : color;
}

TextStyle subtitleStyle(PersonPreferences preferences) => TextStyles.subtitle.copyWith(
  fontSize: TextStyles.subtitle.fontSize! * preferences.subtitleSize.value / 100,
  fontWeight: preferences.isSubtitleBold.value ? FontWeight.w600 : FontWeight.w400,
  color: subtitleColors[preferences.subtitleColor.value],
  shadows: _edges[preferences.subtitleEdge.value],
);

const subtitleColors = {
  SubtitleColor.original: _white,
  SubtitleColor.white: _white,
  SubtitleColor.grey: Color(0xFFBFC4CC),
  SubtitleColor.yellow: Color(0xFFFFE45C),
  SubtitleColor.green: Color(0xFF7CF08A),
  SubtitleColor.cyan: Color(0xFF7CE8F5),
};

const _white = Color(0xFFFFFFFF);
const _black = Color(0xFF000000);
const _light = Color(0x99FFFFFF);
final _edges = {
  SubtitleEdge.shadow: TextStyles.subtitle.shadows,
  SubtitleEdge.outline: [
    for (final x in [-2.0, 0.0, 2.0])
      for (final y in [-2.0, 0.0, 2.0])
        if (x != 0 || y != 0) Shadow(color: _black, offset: Offset(x, y)),
  ],
  SubtitleEdge.raised: const [
    Shadow(color: _light, offset: Offset(-1, -1)),
    Shadow(color: _black, offset: Offset(1, 1)),
    Shadow(color: _black, offset: Offset(2, 2)),
  ],
  SubtitleEdge.depressed: const [
    Shadow(color: _light, offset: Offset(1, 1)),
    Shadow(color: _black, offset: Offset(-1, -1)),
    Shadow(color: _black, offset: Offset(-2, -2)),
  ],
  SubtitleEdge.none: const <Shadow>[],
};

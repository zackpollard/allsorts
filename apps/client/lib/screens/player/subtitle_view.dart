import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/observe.dart';
import '../../theme.dart';

/// Draws subtitles the way this person likes them.
class SubtitleView extends StatelessWidget {
  const SubtitleView({
    super.key,
    required this.text,
    required this.preferences,
    this.insets = const EdgeInsets.only(bottom: margin),
  });

  /// Room between the words and the edge of the screen.
  static const margin = 46.0;

  /// Of the width, so that lines break at the same words on a canvas of any size.
  static const _sides = 0.156;
  static const _sidesBesideMenu = 40.0;

  final SubtitleText text;
  final PersonPreferences preferences;

  /// Room taken by whatever else is at the bottom, and by a menu at the side.
  final EdgeInsets insets;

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
      final sides = insets.horizontal == 0 ? _sides * MediaQuery.sizeOf(context).width : _sidesBesideMenu;
      return Padding(
        padding: insets + EdgeInsets.fromLTRB(sides, margin, sides, 0),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (text.top.isNotEmpty)
              Align(
                alignment: Alignment.topCenter,
                child: _Words(text.top, style: style, background: background, hasColors: hasColors),
              ),
            Align(
              alignment: Alignment(0, 1 - preferences.subtitleHeight.value / 50),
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

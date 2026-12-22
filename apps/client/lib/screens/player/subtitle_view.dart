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
    this.bottomInset = margin,
    this.rightInset = 0,
  });

  /// Room between the words and the edge of the screen.
  static const margin = 46.0;
  static const _sides = 200.0;
  static const _sidesBesideMenu = 40.0;

  final SubtitleText text;
  final PersonPreferences preferences;

  /// Room taken by whatever else is at the bottom.
  final double bottomInset;

  /// Room taken by a menu at the side.
  final double rightInset;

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
      final sides = rightInset == 0 ? _sides : _sidesBesideMenu;
      return Padding(
        padding: EdgeInsets.fromLTRB(sides, margin, sides + rightInset, bottomInset),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (text.top.isNotEmpty)
              Align(
                alignment: Alignment.topCenter,
                child: _Words(text.top, style: style, background: background),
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
                  if (text.main.isNotEmpty) _Words(text.main, style: style, background: background),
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
  const _Words(this.text, {required this.style, required this.background});

  static const _colors = {
    SubtitleBackground.none: Palette.clear,
    SubtitleBackground.shaded: Color(0x99000000),
    SubtitleBackground.solid: Color(0xFF000000),
  };

  /// Hebrew, Arabic and the scripts related to them.
  static final _rightToLeft = RegExp('[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF]');

  final String text;
  final TextStyle style;
  final SubtitleBackground background;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
    decoration: BoxDecoration(color: _colors[background], borderRadius: BorderRadius.circular(4)),
    child: Text(
      text,
      style: style,
      textAlign: TextAlign.center,
      textDirection: _rightToLeft.hasMatch(text) ? TextDirection.rtl : TextDirection.ltr,
    ),
  );
}

TextStyle subtitleStyle(PersonPreferences preferences) => TextStyles.subtitle.copyWith(
  fontSize: TextStyles.subtitle.fontSize! * preferences.subtitleSize.value / 100,
  fontWeight: preferences.isSubtitleBold.value ? FontWeight.w600 : FontWeight.w400,
  color: subtitleColors[preferences.subtitleColor.value],
  shadows: _edges[preferences.subtitleEdge.value],
);

const subtitleColors = {
  SubtitleColor.white: Color(0xFFFFFFFF),
  SubtitleColor.grey: Color(0xFFBFC4CC),
  SubtitleColor.yellow: Color(0xFFFFE45C),
  SubtitleColor.green: Color(0xFF7CF08A),
  SubtitleColor.cyan: Color(0xFF7CE8F5),
};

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

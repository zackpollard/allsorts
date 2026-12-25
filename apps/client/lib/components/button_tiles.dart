import 'dart:math';

import 'package:flutter/widgets.dart';

import '../theme.dart';
import 'room_text.dart';

/// One of a few equal buttons beside each other, with its word below its icon, for a page with no room for a line of
/// buttons.
class ButtonTile extends StatelessWidget {
  const ButtonTile({
    super.key,
    required this.icon,
    required this.label,
    required this.isFocused,
    this.isOn = false,
    this.isFaint = false,
  });

  /// Between two of them.
  static const gap = 8.0;

  static const _height = 60.0;
  static const _padding = EdgeInsets.symmetric(horizontal: 3, vertical: 8);
  static const _lines = 2;

  /// Between the icon and the word.
  static const _gap = 4.0;
  static final _style = TextStyles.label.copyWith(fontSize: 13);

  final Widget? icon;
  final String label;
  final bool isFocused;

  /// Marks what is in force, such as a favourite.
  final bool isOn;

  /// Whether there is nothing to do with it right now.
  final bool isFaint;

  /// Whether all [labels] can be read on tiles that are so [wide]. No word is ever taken apart.
  static bool canHold(Iterable<String> labels, {required double wide, required BuildContext around}) =>
      _canHold(labels, _style, wide: wide - _padding.horizontal, lines: _lines, around: around);

  /// How high a tile that is so [wide] is with this [label], which it can hold.
  static double measure(String label, {required double wide, required BuildContext around}) {
    final words = _measureHeight(label, _style, wide: wide - _padding.horizontal, lines: _lines, around: around);
    return max(_height, _padding.vertical + _Icon.size + _gap + words);
  }

  @override
  Widget build(BuildContext context) {
    final color = switch (this) {
      ButtonTile(isFocused: true) => Palette.onFocus,
      ButtonTile(isOn: true) => Palette.accent,
      ButtonTile(isFaint: true) => Palette.textMuted,
      _ => Palette.text,
    };
    return _Ground(
      label: label,
      isFocused: isFocused,
      isOn: isOn,
      height: _height,
      padding: _padding,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: _gap,
        children: [
          if (icon case final Widget icon) _Icon(color: color, child: icon),
          Text(
            label,
            style: _style.copyWith(color: color),
            maxLines: _lines,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

/// A button over a whole line or an equal part of it: the one thing to do on a page, an answer, or any other where the
/// texts are too large for tiles.
class BroadButton extends StatelessWidget {
  const BroadButton({
    super.key,
    this.icon,
    required this.label,
    this.detail,
    required this.isFocused,
    this.isOn = false,
    this.isCentered = true,
    this.isIconOnly = false,
    this.isQuiet = false,
    this.hasLineForDetail = false,
  });

  /// Between two of them.
  static const gap = 10.0;

  /// At the usual size of texts.
  static const height = 52.0;
  static const _padding = EdgeInsets.symmetric(horizontal: 12, vertical: 8);

  /// Between the icon and the name.
  static const _gap = 12.0;

  final Widget? icon;
  final String label;

  /// See [ButtonName.detail].
  final String? detail;
  final bool isFocused;
  final bool isOn;

  /// Whether its name stands in its middle. Several below each other are easier to read from one line on.
  final bool isCentered;

  /// Whether it is no wider than its icon needs. The name is still read aloud.
  final bool isIconOnly;

  /// Whether it has no ground until the highlight is on it.
  final bool isQuiet;

  /// See [ButtonName.hasLineForDetail].
  final bool hasLineForDetail;

  /// Whether all [labels] fit into so many [lines] on buttons without an icon that are so [wide].
  static bool canHold(Iterable<String> labels, {required double wide, int lines = 1, required BuildContext around}) =>
      _canHold(labels, TextStyles.label, wide: wide - _padding.horizontal, lines: lines, around: around);

  /// How high one with an icon is that is so [wide], with as many lines as its [label] takes.
  static double measure(String label, {required double wide, required BuildContext around}) {
    final room = wide - _padding.horizontal - _Icon.size - _gap;
    return max(height, _padding.vertical + _measureHeight(label, TextStyles.label, wide: room, around: around));
  }

  @override
  Widget build(BuildContext context) {
    final color = switch (this) {
      BroadButton(isFocused: true) => Palette.onFocus,
      BroadButton(isOn: true) => Palette.accent,
      BroadButton(isQuiet: true) => Palette.textMuted,
      _ => Palette.text,
    };
    return _Ground(
      label: [label, ?detail].join(', '),
      isFocused: isFocused,
      isOn: isOn,
      isBare: isQuiet,
      height: height,
      width: isIconOnly ? height : 0,
      padding: _padding,
      child: Row(
        mainAxisAlignment: isCentered ? MainAxisAlignment.center : MainAxisAlignment.start,
        spacing: _gap,
        children: [
          if (icon case final Widget icon) _Icon(color: color, child: icon),
          if (!isIconOnly)
            Flexible(
              child: ButtonName(
                label,
                detail: detail,
                hasLineForDetail: hasLineForDetail,
                color: color,
                isFocused: isFocused,
                textAlign: isCentered ? TextAlign.center : TextAlign.start,
              ),
            ),
        ],
      ),
    );
  }
}

/// What a button says, and in a quieter tone more about it. Where both do not fit into one line, that has the next one
/// for itself.
class ButtonName extends StatelessWidget {
  const ButtonName(
    this.label, {
    super.key,
    this.detail,
    this.hasLineForDetail = false,
    required this.color,
    required this.isFocused,
    this.textAlign = TextAlign.start,
  });

  static const _gap = '  ';
  static const _solidSpace = '\u00a0';

  final String label;

  /// Such as how much is left of a film.
  final String? detail;

  /// Whether that is below the [label] also where one line has room for both.
  final bool hasLineForDetail;
  final Color color;
  final bool isFocused;
  final TextAlign textAlign;

  /// All that it says in one line.
  static String inOneLine(String label, String? detail) => [label, ?detail].join(_gap);

  @override
  Widget build(BuildContext context) {
    final style = TextStyles.label.copyWith(color: color);
    final detail = this.detail;
    if (detail == null) {
      return Text(label, style: style, textAlign: textAlign);
    }

    return Text.rich(
      TextSpan(
        text: '$label${hasLineForDetail ? '\n' : _gap}',
        children: [
          TextSpan(
            text: detail.replaceAll(' ', _solidSpace),
            style: TextStyle(
              color: isFocused ? Palette.surfaceRaised : Palette.textMuted,
              fontSize: hasLineForDetail ? TextStyles.small.fontSize : null,
              fontWeight: hasLineForDetail ? TextStyles.small.fontWeight : null,
            ),
          ),
        ],
      ),
      style: style,
      textAlign: textAlign,
    );
  }
}

/// Whether all [labels] can be read in so many [lines] that are so [wide], with no word taken apart.
bool _canHold(
  Iterable<String> labels,
  TextStyle style, {
  required double wide,
  required int lines,
  required BuildContext around,
}) => labels.every(
  (label) =>
      // Where there is too little room, a text says of itself that its widest word is as wide as a part of it.
      measureText(label, style, around, (text) => text.minIntrinsicWidth) <= wide &&
      measureText(label, style, around, (text) => !text.didExceedMaxLines, width: wide, lines: lines),
);

double _measureHeight(
  String label,
  TextStyle style, {
  required double wide,
  int? lines,
  required BuildContext around,
}) => measureText(label, style, around, (text) => text.height, width: wide, lines: lines);

class _Icon extends StatelessWidget {
  const _Icon({required this.color, required this.child});

  static const size = 22.0;

  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => IconTheme(
    data: IconThemeData(size: size, color: color),
    child: child,
  );
}

class _Ground extends StatelessWidget {
  const _Ground({
    required this.label,
    required this.isFocused,
    required this.isOn,
    this.isBare = false,
    required this.height,
    this.width = 0,
    required this.padding,
    required this.child,
  });

  final String label;
  final bool isFocused;
  final bool isOn;
  final bool isBare;

  /// At least. Large texts need more.
  final double height;
  final double width;
  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: isOn,
    label: label,
    excludeSemantics: true,
    child: Container(
      constraints: BoxConstraints(minHeight: height, minWidth: width),
      padding: padding,
      decoration: BoxDecoration(
        color: isFocused ? Palette.focus : (isBare ? Palette.clear : Palette.surfaceRaised),
        borderRadius: BorderRadius.circular(Sizes.radius),
      ),
      child: child,
    ),
  );
}

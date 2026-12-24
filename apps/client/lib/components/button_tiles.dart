import 'package:flutter/widgets.dart';

import '../theme.dart';
import 'room_text.dart';

/// One of a few equal buttons beside each other, with its word below its icon, for a page with no room for a line of
/// buttons.
class ButtonTile extends StatelessWidget {
  const ButtonTile({super.key, required this.icon, required this.label, required this.isFocused, this.isOn = false});

  /// Between two of them.
  static const gap = 8.0;

  static const _height = 60.0;
  static const _padding = EdgeInsets.symmetric(horizontal: 3, vertical: 8);
  static const _lines = 2;
  static final _style = TextStyles.label.copyWith(fontSize: 13);

  final Widget? icon;
  final String label;
  final bool isFocused;

  /// Marks what is in force, such as a favourite.
  final bool isOn;

  /// Whether all [labels] can be read on tiles that are so [wide]. No word is ever taken apart.
  static bool canHold(Iterable<String> labels, {required double wide, required BuildContext around}) =>
      _canHold(labels, _style, wide: wide - _padding.horizontal, lines: _lines, around: around);

  @override
  Widget build(BuildContext context) {
    final color = isFocused ? Palette.onFocus : (isOn ? Palette.accent : Palette.text);
    return _Ground(
      label: label,
      isFocused: isFocused,
      isOn: isOn,
      height: _height,
      padding: _padding,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 4,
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
    required this.isFocused,
    this.isOn = false,
    this.isCentered = true,
  });

  /// Between two of them.
  static const gap = 10.0;

  static const _height = 52.0;
  static const _padding = EdgeInsets.symmetric(horizontal: 12, vertical: 8);

  final Widget? icon;
  final String label;
  final bool isFocused;
  final bool isOn;

  /// Whether its name stands in its middle. Several below each other are easier to read from one line on.
  final bool isCentered;

  /// Whether all [labels] fit into so many [lines] on buttons without an icon that are so [wide].
  static bool canHold(Iterable<String> labels, {required double wide, int lines = 1, required BuildContext around}) =>
      _canHold(labels, TextStyles.label, wide: wide - _padding.horizontal, lines: lines, around: around);

  @override
  Widget build(BuildContext context) {
    final color = isFocused ? Palette.onFocus : (isOn ? Palette.accent : Palette.text);
    return _Ground(
      label: label,
      isFocused: isFocused,
      isOn: isOn,
      height: _height,
      padding: _padding,
      child: Row(
        mainAxisAlignment: isCentered ? MainAxisAlignment.center : MainAxisAlignment.start,
        spacing: 12,
        children: [
          if (icon case final Widget icon) _Icon(color: color, child: icon),
          Flexible(
            child: Text(
              label,
              style: TextStyles.label.copyWith(color: color),
              textAlign: isCentered ? TextAlign.center : TextAlign.start,
            ),
          ),
        ],
      ),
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
  (label) => measureText(
    label,
    style,
    around,
    (text) => !text.didExceedMaxLines && text.minIntrinsicWidth <= wide,
    width: wide,
    lines: lines,
  ),
);

class _Icon extends StatelessWidget {
  const _Icon({required this.color, required this.child});

  static const _size = 22.0;

  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => IconTheme(
    data: IconThemeData(size: _size, color: color),
    child: child,
  );
}

class _Ground extends StatelessWidget {
  const _Ground({
    required this.label,
    required this.isFocused,
    required this.isOn,
    required this.height,
    required this.padding,
    required this.child,
  });

  final String label;
  final bool isFocused;
  final bool isOn;

  /// At least. Large texts need more.
  final double height;
  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: isOn,
    label: label,
    excludeSemantics: true,
    child: Container(
      constraints: BoxConstraints(minHeight: height),
      padding: padding,
      decoration: BoxDecoration(
        color: isFocused ? Palette.focus : Palette.surfaceRaised,
        borderRadius: BorderRadius.circular(Sizes.radius),
      ),
      child: child,
    ),
  );
}

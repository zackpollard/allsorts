import 'dart:math';

import 'package:flutter/widgets.dart';

import '../theme.dart';
import 'digit_pad.dart';
import 'edges.dart';
import 'panel.dart';
import 'room.dart';

/// Digits to tap for a number that can have a point in it, with what was typed above them. The keys stay where they are,
/// whatever is [found].
class DigitSheet extends StatelessWidget {
  const DigitSheet({
    super.key,
    this.title,
    required this.number,
    required this.found,
    required this.foundHeight,
    required this.button,
    required this.onType,
    required this.onPoint,
    required this.onErase,
  });

  /// Between what was typed, what was found and the keys.
  static const _gap = 12.0;

  /// How wide the keys are where they stand beside what was typed.
  static const _keysBeside = 176.0;

  /// See [Panel.title].
  final String? title;

  /// What was typed, which is a [TypedNumber].
  final Widget number;

  /// What comes of that, and how high it is where there is room for all of it.
  final Widget found;
  final double foundHeight;

  /// The one thing to do with it.
  final Widget button;
  final ValueChanged<String> onType;
  final VoidCallback onPoint;
  final VoidCallback onErase;

  Widget _keys(Size room) =>
      DigitPad(keySize: DigitPad.keyIn(room), onType: onType, onPoint: onPoint, onErase: onErase);

  @override
  Widget build(BuildContext context) => Room.of(context).isLow
      ? Panel(title: title, child: _buildBeside())
      : Panel(title: title, foot: button, child: _buildBelow());

  /// One below the other.
  Widget _buildBelow() => LayoutBuilder(
    builder: (context, room) {
      final above = TypedNumber.heightIn(context) + _gap;
      // In one line with the button below them, which a sheet keeps clear of its sides.
      final side = Panel.isAside(context) ? 0.0 : 8.0;
      return Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                number,
                Flexible(
                  child: SizedBox(height: foundHeight, child: found),
                ),
                const SizedBox(height: _gap),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: side),
            child: _keys(Size(room.maxWidth - 2 * side, room.maxHeight - above - foundHeight)),
          ),
        ],
      );
    },
  );

  /// Where there is too little from top to bottom for that.
  Widget _buildBeside() => LayoutBuilder(
    builder: (context, room) {
      final lower = WithinEdges.lowerOf(context);
      final height = min(room.maxHeight - lower, DigitPad.bestHeight);
      return Container(
        height: height + lower,
        padding: EdgeInsets.only(bottom: lower),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: _gap,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  number,
                  Expanded(child: found),
                  button,
                ],
              ),
            ),
            _keys(Size(_keysBeside, height)),
          ],
        ),
      );
    },
  );
}

/// What was typed so far, as large as fits.
class TypedNumber extends StatelessWidget {
  const TypedNumber(this.typed, {super.key});

  static final _style = TextStyles.display.copyWith(letterSpacing: 4);

  final String typed;

  static double heightIn(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(_style.fontSize!) * _style.height!;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12),
    child: SizedBox(
      height: heightIn(context),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        // A number is read from left to right in every language.
        child: Text(typed.isEmpty ? '–' : typed, style: _style, textDirection: TextDirection.ltr),
      ),
    ),
  );
}

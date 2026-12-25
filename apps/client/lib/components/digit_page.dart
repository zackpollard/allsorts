import 'package:flutter/widgets.dart';

import '../theme.dart';
import 'digit_pad.dart';
import 'room.dart';
import 'room_text.dart';
import 'step_page.dart';

/// What gives way to the keys on a small page, and what is left for them.
typedef _Way = ({TextStyle? titleStyle, bool isHelpBelow, double? keysHeight});

/// Asks a device in a hand for some digits, on a page of their own. All of its keys are in sight, whichever way it is held:
/// on a small page the [help] and the size of the [title] give way to them.
class DigitPage extends StatefulWidget {
  const DigitPage({super.key, required this.title, this.help, required this.digitsHeight, required this.builder});

  final String title;
  final String? help;

  /// How high the digits are, with their message.
  final double digitsHeight;

  /// Builds a [DigitInput] with what stands above its digits, and what is left for the keys below them. On a low page there
  /// stands what they are for, because there the keys have a place beside both.
  final Widget Function(List<Widget> above, double? keysHeight) builder;

  @override
  State<DigitPage> createState() => _DigitPageState();
}

class _DigitPageState extends State<DigitPage> {
  static const _widthBeside = 680.0;

  /// What was typed is still there when the device is turned.
  final _input = GlobalKey();

  /// The first way that leaves the keys of a [page] as much as they need, or the last one. On a low page they stand beside
  /// everything else.
  _Way _arrange(BuildContext context, BoxConstraints page) {
    if (Room.of(context).isLow) {
      return (titleStyle: null, isHelpBelow: RoomText.isLarge(context), keysHeight: null);
    }

    double keysBelow(TextStyle title, {String? help}) =>
        StepPage.heightBelow(context, page, title: widget.title, style: title, text: help) - widget.digitsHeight;
    final height = keysBelow(TextStyles.display, help: widget.help);
    if (height >= DigitPad.leastHeight) {
      return (titleStyle: TextStyles.display, isHelpBelow: false, keysHeight: height);
    }

    final style = [
      TextStyles.display,
      TextStyles.title,
    ].firstWhere((style) => keysBelow(style) >= DigitPad.leastHeight, orElse: () => TextStyles.heading);
    return (titleStyle: style, isHelpBelow: true, keysHeight: keysBelow(style));
  }

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, page) => _build(context, _arrange(context, page)));

  Widget _build(BuildContext context, _Way way) {
    final (:titleStyle, :isHelpBelow, :keysHeight) = way;
    final isLow = Room.of(context).isLow;
    final help = switch (widget.help) {
      final String help => Text(help, style: TextStyles.body.copyWith(color: Palette.textMuted)),
      null => null,
    };
    final above = [
      Semantics(header: true, child: Text(widget.title, style: TextStyles.title)),
      if (!isHelpBelow) ?help,
      const SizedBox(height: 16),
    ];
    return StepPage(
      title: isLow ? null : widget.title,
      titleStyle: titleStyle,
      belowTitle: isLow || isHelpBelow ? null : help,
      width: isLow ? _widthBeside : StepPage.usualWidth,
      isInMiddle: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 24,
        children: [
          KeyedSubtree(key: _input, child: widget.builder(isLow ? above : const [], keysHeight)),
          if (isHelpBelow) ?help,
        ],
      ),
    );
  }
}

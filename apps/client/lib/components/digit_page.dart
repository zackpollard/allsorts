import 'package:flutter/widgets.dart';

import '../theme.dart';
import 'room.dart';
import 'room_text.dart';
import 'step_page.dart';

/// Asks a device in a hand for some digits, on a page of their own. All of its keys are in sight, whichever way it is held.
class DigitPage extends StatefulWidget {
  const DigitPage({super.key, required this.title, this.help, required this.builder});

  final String title;
  final String? help;

  /// Builds a [DigitInput] with what stands above its digits. On a low page that is what they are for, because there the
  /// keys stand beside both.
  final Widget Function(List<Widget> above) builder;

  @override
  State<DigitPage> createState() => _DigitPageState();
}

class _DigitPageState extends State<DigitPage> {
  static const _widthBeside = 680.0;

  /// What was typed is still there when the device is turned.
  final _input = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final isLow = Room.of(context).isLow;
    // Large texts would leave no room for the keys below them.
    final isHelpBelow = RoomText.isLarge(context);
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
      belowTitle: isLow || isHelpBelow ? null : help,
      width: isLow ? _widthBeside : StepPage.usualWidth,
      isInMiddle: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 24,
        children: [
          KeyedSubtree(key: _input, child: widget.builder(isLow ? above : const [])),
          if (isHelpBelow) ?help,
        ],
      ),
    );
  }
}

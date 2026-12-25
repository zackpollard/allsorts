import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../i18n.dart';
import '../icons.dart';
import '../theme.dart';
import 'hand_button.dart';
import 'room.dart';
import 'row_pull.dart';

/// A row with what fingers have at its end: a button for all that can be done with it, and a grip to pull it by.
class RowTools extends StatelessWidget {
  const RowTools({super.key, required this.extent, this.onMore, this.grip, required this.child});

  /// How high the row is.
  final double extent;
  final VoidCallback? onMore;
  final RowGrip? grip;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tools = [
      if (onMore case final onMore?)
        HandButton(
          label: t('more'),
          size: fingerRoom,
          onPress: onMore,
          child: const Icon(AppIcons.more, size: 22, color: Palette.textMuted),
        ),
      ?grip,
    ];
    return Row(
      children: [
        Expanded(child: child),
        // Words need the room beside them, where the row is high enough for both.
        if (Room.of(context).isNarrow && extent >= tools.length * fingerRoom)
          Column(children: [for (final tool in tools) Expanded(child: tool)])
        else
          ...tools,
      ],
    );
  }
}

import 'dart:math';

import 'package:flutter/widgets.dart';

import '../input/remote.dart';
import '../scope.dart';
import '../theme.dart';
import 'edges.dart';
import 'keyboard_room.dart';
import 'room.dart';

/// A page that asks for one thing, for a device in a hand or a small window: a [title], what there is to choose or to type,
/// and the buttons that lead on, in one column. All of it scrolls as one, so nothing is ever out of reach.
class StepPage extends StatelessWidget {
  const StepPage({
    super.key,
    this.title,
    this.belowTitle,
    this.width = usualWidth,
    this.isInMiddle = false,
    this.hasFields = false,
    required this.child,
  });

  /// Whether pages have this form in [context]. It has room for a thumb, and for the keyboard of a phone.
  static bool suits(BuildContext context) {
    final platform = ServicesScope.of(context).platform;
    return platform.isNear && (platform.atHand.value.touch || Room.of(context).isTight);
  }

  static const usualWidth = 440.0;

  /// The [width] of a page with people. Four large faces stand beside each other in it.
  static const widthOfFaces = 560.0;

  static const _gap = 24.0;

  /// Null where the [child] says it.
  final String? title;

  /// More about what the page is for.
  final Widget? belowTitle;

  /// At most.
  final double width;

  /// Whether the [child] stands in the middle of what the title leaves, near a thumb. What is typed stands at the top
  /// instead, where it stays when the keyboard comes. With room to spare all of it is in the middle.
  final bool isInMiddle;

  /// Whether something is typed on it.
  final bool hasFields;
  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: RemoteArea(
      canFocus: false,
      onPress: goToNeighbour,
      child: hasFields ? AboveKeyboard(child: Builder(builder: _buildColumn)) : _buildColumn(context),
    ),
  );

  Widget _buildColumn(BuildContext context) {
    final room = Room.of(context);
    final margins = Room.marginsOf(context).copyWith(top: room.titleTop, bottom: WithinEdges.lowerOf(context) + 20);
    final parts = [
      if (title case final String title) _buildTitle(title),
      Padding(
        padding: EdgeInsets.only(top: title == null ? 0 : _gap),
        child: child,
      ),
    ];
    final isTogether = !room.isTight;
    return LayoutBuilder(
      builder: (context, space) => SingleChildScrollView(
        padding: margins,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: width, minHeight: max(0, space.maxHeight - margins.vertical)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: isTogether || isInMiddle ? MainAxisAlignment.spaceBetween : MainAxisAlignment.start,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: isTogether
                  ? [
                      const SizedBox.shrink(),
                      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: parts),
                      const SizedBox.shrink(),
                    ]
                  : [...parts, const SizedBox.shrink()],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTitle(String title) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      Semantics(header: true, child: Text(title, style: TextStyles.display)),
      ?belowTitle,
    ],
  );
}

/// Has up and down go to what lies there on a page of a few things. Returns whether there was something.
bool goToNeighbour(RemotePress press) {
  final direction = switch (press.key) {
    RemoteKey.up => TraversalDirection.up,
    RemoteKey.down => TraversalDirection.down,
    _ => null,
  };
  return direction != null && FocusManager.instance.primaryFocus!.focusInDirection(direction);
}

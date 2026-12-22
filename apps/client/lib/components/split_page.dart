import 'package:flutter/widgets.dart';

import '../input/remote.dart';
import '../theme.dart';
import 'button_row.dart';
import 'option_menu.dart';

/// A long list with what it belongs to beside it. Left and right move between the two.
class SplitPage extends StatelessWidget {
  const SplitPage({
    super.key,
    required this.picture,
    required this.pictureSize,
    required this.title,
    required this.facts,
    required this.actions,
    required this.actionsNode,
    required this.rows,
    required this.rowsNode,
    this.kicker,
    this.isAutofocused = false,
  });

  static const _sideWidth = 360.0;

  final Widget picture;
  final Size pictureSize;

  /// Above the title, such as the series a season is from.
  final String? kicker;
  final String title;
  final String facts;
  final List<RowAction> actions;
  final FocusNode actionsNode;
  final Widget rows;
  final FocusNode rowsNode;

  /// Whether the remote starts on the actions.
  final bool isAutofocused;

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.left when rowsNode.hasFocus:
        actionsNode.requestFocus();
      case RemoteKey.right when actionsNode.hasFocus && rowsNode.context != null:
        rowsNode.requestFocus();
      case _:
        return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: RemoteArea(
      canFocus: false,
      onPress: _onPress,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: Sizes.gutter + _sideWidth,
            padding: const EdgeInsetsDirectional.only(start: Sizes.gutter - 16, top: Sizes.titleTop),
            child: _side(),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: 30, end: Sizes.gutter),
              child: rows,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _side() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsetsDirectional.only(start: 16, bottom: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(Sizes.radius),
              child: SizedBox.fromSize(size: pictureSize, child: picture),
            ),
            const SizedBox(height: 16),
            if (kicker case final String kicker)
              Text(kicker, style: TextStyles.small, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(title, style: TextStyles.title, maxLines: 2, overflow: TextOverflow.ellipsis),
            if (facts.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(facts, style: TextStyles.small, maxLines: 2, overflow: TextOverflow.ellipsis),
            ],
          ],
        ),
      ),
      Expanded(
        child: OptionList(
          focusNode: actionsNode,
          isAutofocused: isAutofocused,
          onSelect: (option) => option.value.onSelect(),
          options: [for (final action in actions) Option(value: action, label: action.label, icon: action.icon)],
        ),
      ),
    ],
  );
}

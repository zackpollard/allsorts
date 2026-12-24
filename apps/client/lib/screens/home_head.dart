import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/button_row.dart';
import '../components/item_heading.dart';
import '../components/pressable.dart';
import '../components/room.dart';
import '../format.dart';
import '../i18n.dart';
import '../icons.dart';
import 'item_menu.dart';
import 'open_item.dart';
import 'play_item.dart';

/// What someone most likely goes on with, above the rows of their home. One press and it plays.
class HomeHead extends StatelessWidget {
  const HomeHead({super.key, required this.item, required this.focusNode, required this.isAutofocused});

  /// Of a narrow page. It ends where the picture behind it does.
  static const _narrowShare = 0.47;

  /// Where the rows begin on any other page.
  static const _leastHeight = 364.0;
  static const _below = 22.0;

  /// Null while it is not known yet. Its place is kept for it, so that nothing below it moves.
  final BaseItemDto? item;
  final FocusNode focusNode;
  final bool isAutofocused;

  @override
  Widget build(BuildContext context) {
    final room = Room.of(context);
    final page = MediaQuery.sizeOf(context);
    final item = this.item;
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: room.isNarrow ? page.height * _narrowShare : _leastHeight),
      child: Padding(
        padding: Room.marginsOf(
          context,
        ).add(EdgeInsets.only(top: room.isNarrow ? 0 : room.topBar + 14, bottom: _below)),
        child: item == null ? null : _build(context, item, isNarrow: room.isNarrow),
      ),
    );
  }

  /// So few that they fit beside each other on every phone.
  static List<ShortFact> _factsOf(BaseItemDto item) {
    final runtime = item.isPlayable ? item.runtime : null;
    return [
      if (item.episodeCode ?? item.productionYear?.toString() case final String which) ShortFact(which),
      if (runtime != null) ShortFact(formatRuntime(runtime)),
      if (runtime != null && item.resumePosition > Duration.zero)
        ShortFact(t('time_left', {'time': formatRuntime(runtime - item.resumePosition)})),
    ];
  }

  Widget _build(BuildContext context, BaseItemDto item, {required bool isNarrow}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisAlignment: isNarrow ? MainAxisAlignment.end : MainAxisAlignment.start,
    spacing: 16,
    children: [
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 660),
        child: Pressable(
          onPress: () => openItem(context, item),
          onHold: () => unawaited(showItemMenu(context, item)),
          child: ItemHeading.whole(item: item, facts: _factsOf(item), hasOverview: !isNarrow),
        ),
      ),
      ButtonRow(
        focusNode: focusNode,
        isAutofocused: isAutofocused,
        kind: RowKind.start,
        actions: [
          if (canPlayItem(context, item))
            for (final (index, action) in startActions(context, item).indexed)
              RowAction(
                label: action.label,
                icon: action.icon,
                isMain: index == 0,
                isIconOnly: index > 0,
                onSelect: () => unawaited(Future.sync(action.onSelect)),
              ),
          RowAction(
            label: t('more'),
            icon: AppIcons.more,
            isIconOnly: true,
            onSelect: () => unawaited(showItemMenu(context, item)),
          ),
        ],
      ),
    ],
  );
}

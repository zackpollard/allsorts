import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../item_menu.dart';
import 'quiet_load.dart';
import 'request_actions.dart';

/// Hands [builder] what more someone can ask for around [item], a film or series of the library, once [isReady]:
/// a button for the end of its seasons, and what goes into the menu of its page.
class MoreToAsk extends StatelessWidget {
  const MoreToAsk({super.key, required this.item, required this.isReady, required this.about, required this.builder});

  final BaseItemDto item;
  final bool isReady;

  /// What the answer depends on, such as the seasons that are there.
  final Object about;
  final Widget Function(BuildContext context, {RowAction? seasons, required List<ItemAction> actions}) builder;

  @override
  Widget build(BuildContext context) => QuietLoad(
    load: () => loadOwn(context, item),
    isReady: isReady,
    about: about,
    builder: (context, facts, reload) {
      if (facts == null) {
        return builder(context, actions: const []);
      }

      // After a no as well, which may mean that the page was behind.
      Future<void> act(FutureOr<void> Function() act) async {
        await act();
        reload();
      }

      final more = moreSeasons(context, facts);
      return builder(
        context,
        seasons: more == null
            ? null
            : RowAction(label: more.label, icon: more.icon, onSelect: () => unawaited(act(more.onSelect))),
        actions: [
          for (final action in ownPageActions(context, facts))
            ItemAction(label: action.label, icon: action.icon, onSelect: () => act(action.onSelect)),
        ],
      );
    },
  );
}

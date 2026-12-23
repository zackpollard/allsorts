import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../../components/observe.dart';
import '../../scope.dart';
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

  /// Asks again after everything someone here did about a request. That can end long after they stopped waiting for it.
  @override
  Widget build(BuildContext context) => Observe(
    SessionScope.of(context).requests.acts,
    builder: (context, acts) => QuietLoad(
      load: () => loadOwn(context, item),
      isReady: isReady,
      about: (about, acts),
      builder: (context, facts) {
        if (facts == null) {
          return builder(context, actions: const []);
        }

        final more = moreSeasons(context, facts);
        return builder(
          context,
          seasons: more == null ? null : RowAction(label: more.label, icon: more.icon, onSelect: more.onSelect),
          actions: ownPageActions(context, facts),
        );
      },
    ),
  );
}

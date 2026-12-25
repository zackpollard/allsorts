import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../app.dart';
import '../../components/item_grid.dart';
import '../../components/observe.dart';
import '../../components/outside_gate.dart';
import '../../components/pull_to_load.dart';
import '../../components/room.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../item_menu.dart';
import '../open_item.dart';
import '../play_item.dart';
import '../under_title.dart';
import 'request_texts.dart';

/// Opens a long list of titles that are not from our library.
void openOutsideList(BuildContext context, {required String title, required PagedList<BaseItemDto> items}) =>
    unawaited(Navigator.of(context).push(screenRoute<void>(OutsideListScreen(title: title, items: items))));

class OutsideListScreen extends StatelessWidget {
  const OutsideListScreen({super.key, required this.title, required this.items});

  /// Everything of a genre, studio or network.
  OutsideListScreen.about(BuildContext context, BaseItemDto subject, {super.key})
    : title = subject.name ?? '',
      items = SessionScope.of(context).requests.newList(SeerrList.about(subject.outside!));

  final String title;
  final PagedList<BaseItemDto> items;

  @override
  Widget build(BuildContext context) {
    final requests = SessionScope.of(context).requests;
    final room = Room.of(context);
    return OutsideGate(
      child: ColoredBox(
        color: Palette.background,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // A small page has it beside the arrow.
            if (room.isTight)
              SizedBox(
                height: room.topBar,
                child: Stack(children: [TitleAbove(title)]),
              )
            else ...[
              SizedBox(height: room.titleTop),
              Padding(
                padding: Room.marginsOf(context),
                child: Text(title, style: TextStyles.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              const SizedBox(height: Sizes.listTop),
            ],
            Expanded(
              child: PullToLoad(
                onLoad: items.renew,
                child: Observe(
                  requests.revision,
                  builder: (context, _) => ItemGrid(
                    items: items,
                    isAutofocused: true,
                    caption: (item) => captionOutside(requests, item),
                    onSelect: (item) => openItem(context, item),
                    onHold: (item) => unawaited(showItemMenu(context, item)),
                    onPlay: (item) => playWithKey(context, item),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

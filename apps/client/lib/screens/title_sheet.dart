import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/item_card.dart';
import '../components/question.dart';
import '../format.dart';
import '../scope.dart';
import '../theme.dart';
import 'action_sheet.dart';
import 'item_menu.dart';

/// Asks what to do with an [item], on a page with little room. It opens at once with what the card knows, and asks the
/// server for the rest. [find] says what can be done with either. Null when it was put away.
Future<ItemAction?> showTitleSheet(
  BuildContext context,
  BaseItemDto item, {
  required List<ItemAction> Function(BaseItemDto item) find,
}) => showOver(context, (_) => TitleSheet(item: item, find: find));

/// What a title is, how far someone has come with it, and what can be done with it.
class TitleSheet extends StatefulWidget {
  const TitleSheet({super.key, required this.item, required this.find});

  final BaseItemDto item;
  final List<ItemAction> Function(BaseItemDto item) find;

  @override
  State<TitleSheet> createState() => _TitleSheetState();
}

class _TitleSheetState extends State<TitleSheet> {
  late BaseItemDto _item = widget.item;

  @override
  void initState() {
    super.initState();
    unawaited(_complete());
  }

  /// Some of it, such as whether the item may be deleted, takes a request.
  Future<void> _complete() async {
    final logger = ServicesScope.of(context).logger;
    try {
      final item = await SessionScope.of(context).library.getItem(widget.item.id!);
      if (mounted) {
        setState(() => _item = item);
      }
    } on Exception catch (error, stack) {
      logger.error('The rest of the menu did not load', error, stack);
    }
  }

  @override
  Widget build(BuildContext context) => ActionSheet(
    heading: _Title(item: _item),
    actions: widget.find(_item),
  );
}

/// The picture of an item with its name and how much of it is left.
class _Title extends StatelessWidget {
  const _Title({required this.item});

  static const _height = 72.0;

  final BaseItemDto item;

  @override
  Widget build(BuildContext context) {
    final artwork = item.isMusic ? item.poster : item.wide ?? item.poster;
    final isWide = !item.isMusic && item.wide != null;
    final size = isWide ? const Size(_height * 16 / 9, _height) : const Size.square(_height);
    final (:title, :detail) = captionAnywhere(item);
    final facts = [
      if (item.type != BaseItemKind.episode) ?detail,
      if (!item.isHolder)
        if (item.runtime case final Duration runtime) formatRuntime(runtime),
      if (item.remaining case final Duration left) formatLeft(left),
    ];
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 16, end: 16, bottom: 14),
      child: Row(
        spacing: 16,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(Sizes.radius),
            child: SizedBox.fromSize(
              size: size,
              child: ItemPicture(item: item, artwork: artwork, width: size.width),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(title, style: TextStyles.heading, maxLines: 3, overflow: TextOverflow.ellipsis),
                if (item.type == BaseItemKind.episode && detail != null)
                  Text(detail, style: TextStyles.small, maxLines: 2, overflow: TextOverflow.ellipsis),
                if (facts.isNotEmpty)
                  Text(facts.join('   '), style: TextStyles.small, maxLines: 2, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

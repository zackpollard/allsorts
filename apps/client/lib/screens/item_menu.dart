import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/option_menu.dart';
import '../i18n.dart';
import '../icons.dart';
import '../scope.dart';
import 'open_item.dart';
import 'photos/photo_info.dart';

class ItemAction {
  const ItemAction({required this.label, required this.icon, required this.onSelect});

  final String label;
  final IconData icon;
  final FutureOr<void> Function() onSelect;
}

/// What can be done with an item wherever it is shown, for when select is held down on it.
List<ItemAction> itemActions(BuildContext context, BaseItemDto item) {
  final session = SessionScope.of(context);
  final library = session.library;
  final player = session.player;
  return [
    if (item.isPlayable) ...[
      ItemAction(
        label: item.resumePosition > Duration.zero ? t('resume_now') : t('play'),
        icon: AppIcons.play,
        onSelect: () => player.play(item, from: item.resumePosition),
      ),
      if (item.resumePosition > Duration.zero)
        ItemAction(label: t('play_from_start'), icon: AppIcons.replay, onSelect: () => player.play(item)),
    ],
    ItemAction(
      label: t('open_details'),
      icon: AppIcons.info,
      onSelect: () => item.type == BaseItemKind.photo ? showPhotoInfo(context, item) : openItem(context, item),
    ),
    if (item.type != BaseItemKind.photo && item.type != BaseItemKind.photoAlbum)
      ItemAction(
        label: t(item.isPlayed ? 'mark_unwatched' : 'mark_watched'),
        icon: AppIcons.check,
        onSelect: () => library.setPlayed(item.id!, isPlayed: !item.isPlayed),
      ),
    ItemAction(
      label: t(item.isFavorite ? 'favorite_remove' : 'favorite_add'),
      icon: item.isFavorite ? AppIcons.favorite : AppIcons.favoriteBorder,
      onSelect: () => library.setFavorite(item.id!, isFavorite: !item.isFavorite),
    ),
  ];
}

Future<void> showItemMenu(BuildContext context, BaseItemDto item) async {
  final logger = ServicesScope.of(context).logger;
  final choice = await showOptions(
    context,
    title: item.name ?? '',
    options: [
      for (final action in itemActions(context, item)) Option(value: action, label: action.label, icon: action.icon),
    ],
  );
  try {
    await choice?.value.onSelect();
  } on Exception catch (error, stack) {
    logger.error('${choice?.value.label} failed', error, stack);
  }
}

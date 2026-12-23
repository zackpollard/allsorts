import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/button_row.dart';
import '../components/option_menu.dart';
import '../components/toasts.dart';
import '../constants.dart';
import '../i18n.dart';
import '../icons.dart';
import '../scope.dart';
import 'attempt.dart';
import 'books/book_screen.dart';
import 'details/media_info_page.dart';
import 'item_dialogs.dart';
import 'live_tv/live_tv_actions.dart';
import 'open_item.dart';
import 'photos/photo_info.dart';
import 'play_item.dart';
import 'remote/device_panel.dart';
import 'requests/request_actions.dart';
import 'subtitle_files.dart';

class ItemAction {
  const ItemAction({required this.label, required this.icon, required this.onSelect});

  final String label;
  final IconData icon;
  final FutureOr<void> Function() onSelect;
}

/// What can be done with an item wherever it is shown, for when select is held down on it.
///
/// [special] is what only the list it is in can do, such as moving it within a playlist. [pageId] is what
/// the page around it is about: nothing leads there again, and its own menu leaves out what has a button there.
List<ItemAction> itemActions(
  BuildContext context,
  BaseItemDto item, {
  List<ItemAction> special = const [],
  String? pageId,
}) => [
  if (item.id != pageId) ..._playActions(context, item),
  ...special,
  if (item.id != pageId) ...[
    // Songs have no page.
    if (!item.isSong)
      ItemAction(
        label: t('open_details'),
        icon: AppIcons.info,
        onSelect: () => item.type == BaseItemKind.photo ? showPhotoInfo(context, item) : openItem(context, item),
      ),
    if (item.canMarkPlayed) playedAction(context, item),
    if (item.canFavorite) favoriteAction(context, item),
  ],
  if (canPlayItem(context, item))
    ItemAction(label: t('play_on'), icon: AppIcons.cast, onSelect: () => playOnDevice(context, item)),
  ..._listActions(context, item),
  ..._linkActions(context, item, pageId: pageId),
  ..._fileActions(context, item, isOwnPage: item.id == pageId),
];

List<ItemAction> _playActions(BuildContext context, BaseItemDto item) {
  if (canReadItem(context, item)) {
    return [
      ItemAction(
        label: t(item.isStarted ? 'read_on' : 'read'),
        icon: AppIcons.book,
        onSelect: () => openBook(context, item),
      ),
      if (item.isStarted)
        ItemAction(
          label: t('read_from_start'),
          icon: AppIcons.replay,
          onSelect: () => openBook(context, item, isFromStart: true),
        ),
    ];
  }

  if (!canPlayItem(context, item)) {
    return const [];
  }

  final player = SessionScope.of(context).player;
  final isResumable = !item.isHolder && item.resumePosition > Duration.zero;
  return [
    ItemAction(
      label: isResumable ? t('resume_now') : t('play'),
      icon: AppIcons.play,
      onSelect: () => playItem(context, item),
    ),
    if (isResumable) ItemAction(label: t('play_from_start'), icon: AppIcons.replay, onSelect: () => player.play(item)),
    if (item.isHolder)
      ItemAction(label: t('shuffle'), icon: AppIcons.shuffle, onSelect: () => shuffleItem(context, item)),
    ...queueActions(context, item),
    if (item.isMusic)
      ItemAction(
        label: t('instant_mix'),
        icon: AppIcons.mix,
        onSelect: () => SessionScope.of(context).music.playMix(item),
      ),
  ];
}

/// What can be done with music while other music plays.
List<ItemAction> queueActions(BuildContext context, BaseItemDto item) {
  final music = SessionScope.of(context).music;
  if (music.song.value == null || !(item.isMusic || item.isHeard)) {
    return const [];
  }

  return [
    ItemAction(label: t('play_after_this'), icon: AppIcons.next, onSelect: () => music.addToQueue(item, isNext: true)),
    ItemAction(label: t('queue_add'), icon: AppIcons.queue, onSelect: () => music.addToQueue(item)),
  ];
}

ItemAction playedAction(BuildContext context, BaseItemDto item) {
  final library = SessionScope.of(context).library;
  return ItemAction(
    label: item.isBook
        ? t(item.isPlayed ? 'mark_unfinished' : 'mark_finished')
        : t(item.isPlayed ? 'mark_unwatched' : 'mark_watched'),
    icon: item.isPlayed ? AppIcons.watched : AppIcons.check,
    onSelect: () => attempt(context, () => library.setPlayed(item.id!, isPlayed: !item.isPlayed)),
  );
}

/// [onSelect] is for what shows [item] without loading it again.
ItemAction favoriteAction(BuildContext context, BaseItemDto item, {FutureOr<void> Function()? onSelect}) {
  final library = SessionScope.of(context).library;
  return ItemAction(
    label: t(item.isFavorite ? 'favorite_remove' : 'favorite_add'),
    icon: item.isFavorite ? AppIcons.favorite : AppIcons.favoriteBorder,
    onSelect: onSelect ?? () => attempt(context, () => library.setFavorite(item.id!, isFavorite: !item.isFavorite)),
  );
}

List<ItemAction> _listActions(BuildContext context, BaseItemDto item) {
  final session = SessionScope.of(context);
  return [
    if (PinnedRow.canBe(item)) _pinAction(context, item),
    if (item.canPlay && !item.isHolder && item.isInProgress)
      ItemAction(
        label: t('remove_from_continue'),
        icon: AppIcons.close,
        onSelect: () => attempt(context, () => session.editor.forgetPosition(item.id!)),
      ),
    if (item.canJoinPlaylist)
      ItemAction(label: t('add_to_playlist'), icon: AppIcons.playlistAdd, onSelect: () => addToPlaylist(context, item)),
    if (item.canJoinCollection && session.profile.canManageCollections)
      ItemAction(
        label: t('add_to_collection'),
        icon: AppIcons.collection,
        onSelect: () => addToCollection(context, item),
      ),
  ];
}

ItemAction _pinAction(BuildContext context, BaseItemDto item) {
  final rows = SessionScope.of(context).home.rows;
  final toasts = ServicesScope.of(context).toasts;
  return rows.has(item)
      ? ItemAction(label: t('home_unpin'), icon: AppIcons.home, onSelect: () => rows.remove(item.id!))
      : ItemAction(
          label: t('home_pin'),
          icon: AppIcons.home,
          onSelect: () {
            rows.pin(item);
            toasts.show(Toast(t('home_pinned'), icon: AppIcons.home, subject: 'home'));
          },
        );
}

/// The way to whatever the item is part of.
List<ItemAction> _linkActions(BuildContext context, BaseItemDto item, {required String? pageId}) {
  ItemAction? link(String label, IconData icon, BaseItemDto to) =>
      to.id == null || to.id == pageId || to.type == item.type
      ? null
      : ItemAction(label: label, icon: icon, onSelect: () => openItem(context, to));

  final artists = item.artistItems.isEmpty ? item.albumArtists : item.artistItems;
  return [
    ?link(
      t('go_to_series'),
      AppIcons.series,
      BaseItemDto.of(id: item.seriesId, type: BaseItemKind.series, name: item.seriesName),
    ),
    ?link(
      t('go_to_season'),
      AppIcons.folder,
      BaseItemDto.of(
        id: item.seasonId,
        type: BaseItemKind.season,
        name: item.seasonName,
        seriesId: item.seriesId,
        seriesName: item.seriesName,
      ),
    ),
    ?link(
      t('go_to_album'),
      AppIcons.album,
      BaseItemDto.of(id: item.albumId, type: BaseItemKind.musicAlbum, name: item.album),
    ),
    for (final artist in artists.take(artistLinkLimit))
      ?link(
        t('go_to_artist', {'name': artist.name ?? ''}),
        AppIcons.person,
        BaseItemDto.of(id: artist.id, type: BaseItemKind.musicArtist, name: artist.name),
      ),
  ];
}

/// About the files on the server. The most dangerous comes last.
List<ItemAction> _fileActions(BuildContext context, BaseItemDto item, {required bool isOwnPage}) {
  final Profile(isAdministrator: isAdmin, :canManageSubtitles) = SessionScope.of(context).profile;
  final version = findOwnVersion(item);
  return [
    if (item.mediaSources.isNotEmpty)
      ItemAction(label: t('media_info'), icon: AppIcons.info, onSelect: () => openMediaInfo(context, item)),
    if (version != null && canManageSubtitles && item.canFindSubtitles)
      ItemAction(
        label: t('search_subtitles'),
        icon: AppIcons.subtitles,
        onSelect: () => findSubtitles(context, item, version),
      ),
    if (version != null && isAdmin && version.subtitleFiles.isNotEmpty)
      ItemAction(
        label: t('delete_subtitles'),
        icon: AppIcons.subtitles,
        onSelect: () => deleteSubtitles(context, version),
      ),
    if (isAdmin && item.canRefresh)
      ItemAction(label: t('refresh'), icon: AppIcons.refresh, onSelect: () => refreshItem(context, item)),
    if (isAdmin && item.mediaSources.any((source) => source.type == MediaSourceType.grouping))
      ItemAction(label: t('split_versions'), icon: AppIcons.versions, onSelect: () => splitVersions(context, item)),
    if (item.canDelete ?? false)
      ItemAction(
        label: t('delete'),
        icon: AppIcons.delete,
        onSelect: () => isOwnPage ? _deleteAndLeave(context, item) : deleteItem(context, item),
      ),
  ];
}

Future<void> _deleteAndLeave(BuildContext context, BaseItemDto item) async {
  final navigator = Navigator.of(context);
  final page = ModalRoute.of(context);
  // Deleting takes a while, so someone may have left the page or gone on from it.
  if (await deleteItem(context, item) && page != null && page.isActive) {
    page.isCurrent ? navigator.pop() : navigator.removeRoute(page);
  }
}

/// The heart on a page about [item], which loads again once the server has taken the change.
RowAction favoriteButton(BuildContext context, BaseItemDto item, {bool isIconOnly = false}) => RowAction(
  label: t('favorite'),
  icon: item.isFavorite ? AppIcons.favorite : AppIcons.favoriteBorder,
  isOn: item.isFavorite,
  isIconOnly: isIconOnly,
  onSelect: favoriteAction(context, item).onSelect,
);

/// The button that opens the menu of a page about [item]. Null when there would be nothing in it.
RowAction? moreAction(
  BuildContext context,
  BaseItemDto item, {
  List<ItemAction> special = const [],
  bool isIconOnly = false,
}) => itemActions(context, item, special: special, pageId: item.id).isEmpty
    ? null
    : RowAction(
        label: t('more'),
        icon: AppIcons.more,
        isIconOnly: isIconOnly,
        onSelect: () => unawaited(showItemMenu(context, item, special: special, pageId: item.id)),
      );

/// Opens at once with what the card knows. Some of it, such as whether the item may be deleted, takes a request.
Future<void> showItemMenu(
  BuildContext context,
  BaseItemDto item, {
  List<ItemAction> special = const [],
  String? pageId,
}) async {
  if (item.isOutside) {
    return showOutsideMenu(context, item);
  }

  if (showBroadcastMenu(context, item)) {
    return;
  }

  final library = SessionScope.of(context).library;
  final known = itemActions(context, item, special: special, pageId: pageId);
  await showActionMenu(
    context,
    title: item.name ?? '',
    actions: known,
    complete: item.id == pageId
        ? null
        : () async {
            final full = await library.getItem(item.id!);
            return context.mounted ? itemActions(context, full, special: special, pageId: pageId) : known;
          },
  );
}

/// Opens at once with [actions]. When all of them take a request, what [complete] brings replaces them.
Future<void> showActionMenu(
  BuildContext context, {
  required String title,
  required List<ItemAction> actions,
  Future<List<ItemAction>> Function()? complete,
}) async {
  final logger = ServicesScope.of(context).logger;
  List<Option<ItemAction>> list(List<ItemAction> actions) => [
    for (final action in actions) Option(value: action, label: action.label, icon: action.icon),
  ];

  Future<List<Option<ItemAction>>> update(Future<List<ItemAction>> Function() complete) async {
    try {
      return list(await complete());
    } on Exception catch (error, stack) {
      logger.error('The rest of the menu did not load', error, stack);
      return list(actions);
    }
  }

  final choice = await showOptions(
    context,
    title: title,
    options: list(actions),
    update: complete == null ? null : update(complete),
  );
  if (choice == null || !context.mounted) {
    return;
  }

  try {
    await choice.value.onSelect();
  } on Exception catch (error, stack) {
    logger.error('${choice.value.label} failed', error, stack);
  }
}

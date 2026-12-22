import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/option_menu.dart';
import '../components/question.dart';
import '../i18n.dart';
import '../icons.dart';
import '../scope.dart';
import 'attempt.dart';
import 'text_entry_screen.dart';

/// Lets someone choose one of their playlists, or make a new one, and puts the item in it.
Future<void> addToPlaylist(BuildContext context, BaseItemDto item) {
  final playlists = SessionScope.of(context).playlists;
  return _addTo(
    context,
    item,
    title: t('add_to_playlist'),
    newLabel: t('new_playlist'),
    nameTitle: t('playlist_name'),
    getAll: playlists.getEditable,
    add: (id) => playlists.add(id, [item.id!]),
    create: (name) => playlists.create(name, itemIds: [item.id!]),
  );
}

Future<void> addToCollection(BuildContext context, BaseItemDto item) {
  final collections = SessionScope.of(context).collections;
  return _addTo(
    context,
    item,
    title: t('add_to_collection'),
    newLabel: t('new_collection'),
    nameTitle: t('collection_name'),
    getAll: collections.getAll,
    add: (id) => collections.add(id, [item.id!]),
    create: (name) => collections.create(name, itemIds: [item.id!]),
  );
}

Future<void> _addTo(
  BuildContext context,
  BaseItemDto item, {
  required String title,
  required String newLabel,
  required String nameTitle,
  required Future<List<BaseItemDto>> Function() getAll,
  required Future<void> Function(String id) add,
  required Future<void> Function(String name) create,
}) async {
  final isNew = Option<BaseItemDto?>(value: null, label: newLabel, icon: AppIcons.add);
  final choice = await showOptions(
    context,
    title: title,
    options: [isNew],
    update: _listAll(context, isNew, () async => (await getAll()).where((other) => other.id != item.id)),
  );
  if (choice == null || !context.mounted) {
    return;
  }

  if (choice.value case final BaseItemDto chosen) {
    await attempt(context, () => add(chosen.id!), done: t('added_to', {'name': chosen.name ?? ''}));
    return;
  }

  final name = (await enterText(context, title: nameTitle))?.trim();
  if (name != null && name.isNotEmpty && context.mounted) {
    await attempt(context, () => create(name), done: t('added_to', {'name': name}));
  }
}

Future<List<Option<BaseItemDto?>>> _listAll(
  BuildContext context,
  Option<BaseItemDto?> isNew,
  Future<Iterable<BaseItemDto>> Function() getAll,
) async {
  final options = [isNew];
  await attempt(context, () async {
    for (final item in await getAll()) {
      options.add(Option(value: item, label: item.name ?? ''));
    }
  });
  return options;
}

/// Asks first, because the files go too. Returns whether the item is gone.
Future<bool> deleteItem(BuildContext context, BaseItemDto item) async {
  final editor = SessionScope.of(context).editor;
  final name = [?item.seriesName, ?item.episodeCode, ?item.name].join(' · ');
  final isSure = await askQuestion(
    context,
    title: t('delete_question', {'name': name}),
    detail: _describeLoss(item),
    // The remote starts on the first one, and this cannot be undone.
    answers: [(t('keep'), false), (t('delete'), true)],
  );
  if (isSure != true || !context.mounted) {
    return false;
  }

  return attempt(context, () => editor.delete(item.id!), done: t('deleted', {'name': name}));
}

String _describeLoss(BaseItemDto item) => switch (item.type) {
  BaseItemKind.playlist || BaseItemKind.boxSet => t('delete_detail_list'),
  BaseItemKind.series ||
  BaseItemKind.season => plural('delete_detail_episodes', item.recursiveItemCount ?? item.childCount ?? 0),
  // The server deletes the whole folder of a film, whichever version is chosen.
  _ when item.isFolder ?? false => t('delete_detail_folder'),
  _ => plural('delete_detail_versions', max(1, item.mediaSources.length)),
};

Future<void> refreshItem(BuildContext context, BaseItemDto item) async {
  final editor = SessionScope.of(context).editor;
  final choice = await showOptions(
    context,
    title: t('refresh'),
    options: [for (final kind in RefreshKind.values) Option(value: kind, label: _describeRefresh(kind))],
  );
  if (choice != null && context.mounted) {
    await attempt(context, () => editor.refresh(item.id!, choice.value), done: t('refresh_started'));
  }
}

String _describeRefresh(RefreshKind kind) => switch (kind) {
  RefreshKind.newFiles => t('refresh_new_files'),
  RefreshKind.missing => t('refresh_missing'),
  RefreshKind.replaceText => t('refresh_replace_text'),
  RefreshKind.replaceAll => t('refresh_replace_all'),
};

Future<void> splitVersions(BuildContext context, BaseItemDto item) async {
  final editor = SessionScope.of(context).editor;
  final isSure = await askQuestion(
    context,
    title: t('split_versions_question', {'count': item.mediaSources.length}),
    detail: t('split_versions_detail'),
    answers: [(t('split_versions'), true), (t('cancel'), false)],
  );
  if ((isSure ?? false) && context.mounted) {
    await attempt(context, () => editor.splitVersions(item.id!));
  }
}

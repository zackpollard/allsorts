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

/// Where someone wants to put something: a list that is there, or a new one with a name.
typedef ChosenList = ({String? id, String name});

/// Lets someone choose one of their playlists, or make a new one, and puts the item in it.
Future<void> addToPlaylist(BuildContext context, BaseItemDto item) async {
  final playlists = SessionScope.of(context).playlists;
  final chosen = await choosePlaylist(context, without: {item.id});
  if (chosen != null && context.mounted) {
    await _addTo(context, item, chosen, add: playlists.add, create: playlists.create);
  }
}

Future<void> addToCollection(BuildContext context, BaseItemDto item) async {
  final collections = SessionScope.of(context).collections;
  final chosen = await chooseCollection(context, without: {item.id});
  if (chosen != null && context.mounted) {
    await _addTo(context, item, chosen, add: collections.add, create: collections.create);
  }
}

Future<void> _addTo(
  BuildContext context,
  BaseItemDto item,
  ChosenList list, {
  required Future<void> Function(String id, List<String> itemIds) add,
  required Future<void> Function(String name, {List<String> itemIds}) create,
}) => attempt(
  context,
  () => switch (list.id) {
    final String id => add(id, [item.id!]),
    null => create(list.name, itemIds: [item.id!]),
  },
  done: t('added_to', {'name': list.name}),
);

/// One of the playlists that this person may add to, leaving out those that cannot go into themselves.
Future<ChosenList?> choosePlaylist(BuildContext context, {required Set<String?> without}) => _chooseList(
  context,
  title: t('add_to_playlist'),
  newLabel: t('new_playlist'),
  nameTitle: t('playlist_name'),
  without: without,
  getAll: SessionScope.of(context).playlists.getEditable,
);

Future<ChosenList?> chooseCollection(BuildContext context, {required Set<String?> without}) => _chooseList(
  context,
  title: t('add_to_collection'),
  newLabel: t('new_collection'),
  nameTitle: t('collection_name'),
  without: without,
  getAll: SessionScope.of(context).collections.getAll,
);

Future<ChosenList?> _chooseList(
  BuildContext context, {
  required String title,
  required String newLabel,
  required String nameTitle,
  required Set<String?> without,
  required Future<List<BaseItemDto>> Function() getAll,
}) async {
  final isNew = Option<BaseItemDto?>(value: null, label: newLabel, icon: AppIcons.add);
  final choice = await showOptions(
    context,
    title: title,
    options: [isNew],
    update: _listAll(context, isNew, () async => (await getAll()).where((list) => !without.contains(list.id))),
  );
  if (choice == null || !context.mounted) {
    return null;
  }

  if (choice.value case final BaseItemDto chosen) {
    return (id: chosen.id, name: chosen.name ?? '');
  }

  final name = (await enterText(context, title: nameTitle))?.trim();
  return name == null || name.isEmpty ? null : (id: null, name: name);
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
  final kind = await chooseRefresh(context);
  if (kind != null && context.mounted) {
    await attempt(context, () => editor.refresh(item.id!, kind), done: t('refresh_started'));
  }
}

/// Asks how thoroughly the server is to look.
Future<RefreshKind?> chooseRefresh(BuildContext context) async {
  final choice = await showOptions(
    context,
    title: t('refresh'),
    options: [for (final kind in RefreshKind.values) Option(value: kind, label: _describeRefresh(kind))],
  );
  return choice?.value;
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

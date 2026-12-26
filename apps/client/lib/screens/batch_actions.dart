import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/question.dart';
import '../i18n.dart';
import '../icons.dart';
import '../scope.dart';
import 'downloads/take_along.dart';
import 'item_dialogs.dart';

/// What is about to be done with several titles, once all that has to be asked was answered. [describe] says it of so many
/// that it was done with. Null where that was said already.
typedef BatchTask = ({Future<BatchResult> Function(BatchWork work) run, String? Function(int count) describe});

/// Something that can be done with several titles at once.
class BatchAction {
  const BatchAction({required this.label, required this.icon, required this.ask, this.word, this.isOn = false});

  final String label;

  /// Says it shorter, for what people do most. See `RowAction.word`.
  final String? word;
  final IconData icon;

  /// Whether that is in force for all of them, so that this takes it back.
  final bool isOn;

  /// Asks what has to be known first. Null when somebody thought better of it.
  final Future<BatchTask?> Function() ask;
}

/// What can be done with all of [titles], for those among them where it makes sense. What only the server can allow, see
/// [BatchEditor.findRights], is there once that has said so.
List<BatchAction> batchActions(BuildContext context, List<BaseItemDto> titles) => [
  ?_playedAction(context, [...titles.where((title) => title.canMarkPlayed)]),
  ?_favoriteAction(context, [...titles.where((title) => title.canFavorite)]),
  ?_playlistAction(context, [...titles.where((title) => title.canJoinPlaylist)]),
  ?_collectionAction(context, [...titles.where((title) => title.canJoinCollection)]),
  ..._downloadActions(context, [...titles.where((title) => mayTakeAlong(SessionScope.of(context), title))]),
  ..._keeperActions(context, titles),
  if (titles.isNotEmpty && titles.every((title) => title.canDelete ?? false)) _deleteAction(context, titles),
];

/// Whether the server may allow this person to delete some of [titles], which it says of each one alone.
bool mayDeleteSome(BuildContext context, List<BaseItemDto> titles) {
  final policy = SessionScope.of(context).profile.policy;
  return (policy?.enableContentDeletion ?? false) ||
      (policy?.enableContentDeletionFromFolders.isNotEmpty ?? false) ||
      // Everybody may delete a playlist of their own.
      titles.any((title) => title.type == BaseItemKind.playlist);
}

BatchAction? _playedAction(BuildContext context, List<BaseItemDto> titles) {
  if (titles.isEmpty) {
    return null;
  }

  final batches = SessionScope.of(context).batches;
  final areBooks = titles.every((title) => title.isBook);
  final arePlayed = titles.every((title) => title.isPlayed);
  final (label, describe) = switch ((areBooks, arePlayed)) {
    (false, false) => (t('mark_watched'), (int count) => plural('batch_watched', count)),
    (false, true) => (t('mark_unwatched'), (int count) => plural('batch_unwatched', count)),
    (true, false) => (t('mark_finished'), (int count) => plural('batch_finished', count)),
    (true, true) => (t('mark_unfinished'), (int count) => plural('batch_unfinished', count)),
  };
  return BatchAction(
    label: label,
    word: t(areBooks ? 'finished' : 'watched'),
    icon: arePlayed ? AppIcons.watched : AppIcons.check,
    isOn: arePlayed,
    ask: () async => (run: (work) => batches.setPlayed(titles, isPlayed: !arePlayed, work: work), describe: describe),
  );
}

BatchAction? _favoriteAction(BuildContext context, List<BaseItemDto> titles) {
  if (titles.isEmpty) {
    return null;
  }

  final batches = SessionScope.of(context).batches;
  final areFavorites = titles.every((title) => title.isFavorite);
  return BatchAction(
    label: t(areFavorites ? 'favorite_remove' : 'favorite_add'),
    word: t('favorite'),
    icon: areFavorites ? AppIcons.favorite : AppIcons.favoriteBorder,
    isOn: areFavorites,
    ask: () async => (
      run: (work) => batches.setFavorite(titles, isFavorite: !areFavorites, work: work),
      describe: (count) => areFavorites ? plural('batch_unfavorite', count) : plural('batch_favorite', count),
    ),
  );
}

BatchAction? _playlistAction(BuildContext context, List<BaseItemDto> titles) {
  if (titles.isEmpty) {
    return null;
  }

  final Session(:batches, :playlists) = SessionScope.of(context);
  return BatchAction(
    label: t('add_to_playlist'),
    word: t('playlist'),
    icon: AppIcons.playlistAdd,
    ask: () async => _addingTo(
      await choosePlaylist(context, without: _idsOf(titles).toSet()),
      add: (id) => batches.addToPlaylist(id, titles),
      create: (name) => playlists.create(name, itemIds: _idsOf(titles)),
    ),
  );
}

BatchAction? _collectionAction(BuildContext context, List<BaseItemDto> titles) {
  final Session(:batches, :collections, :profile) = SessionScope.of(context);
  if (titles.isEmpty || !profile.canManageCollections) {
    return null;
  }

  return BatchAction(
    label: t('add_to_collection'),
    icon: AppIcons.collection,
    ask: () async => _addingTo(
      await chooseCollection(context, without: _idsOf(titles).toSet()),
      add: (id) => batches.addToCollection(id, titles),
      create: (name) => collections.create(name, itemIds: _idsOf(titles)),
    ),
  );
}

List<String> _idsOf(List<BaseItemDto> titles) => [for (final title in titles) title.id!];

BatchTask? _addingTo(
  ChosenList? list, {
  required Future<BatchResult> Function(String id) add,
  required Future<void> Function(String name) create,
}) => list == null
    ? null
    : (
        run: (_) async {
          if (list.id case final String id) {
            return add(id);
          }

          await create(list.name);
          return const BatchResult();
        },
        describe: (_) => t('added_to', {'name': list.name}),
      );

List<BatchAction> _downloadActions(BuildContext context, List<BaseItemDto> titles) {
  Future<BatchTask?> ask({required bool isAsked}) async => await takeAlong(context, titles, isAsked: isAsked)
      ? (run: (_) async => const BatchResult(), describe: (_) => null)
      : null;

  return [
    if (titles.isNotEmpty) BatchAction(label: t('download'), icon: AppIcons.download, ask: () => ask(isAsked: false)),
    if (titles.any(SessionScope.of(context).profile.canShrink))
      BatchAction(label: t('download_as'), icon: AppIcons.quality, ask: () => ask(isAsked: true)),
  ];
}

/// What only somebody who looks after the server may do.
List<BatchAction> _keeperActions(BuildContext context, List<BaseItemDto> titles) {
  final Session(:batches, :profile) = SessionScope.of(context);
  if (!profile.isAdministrator || titles.isEmpty) {
    return const [];
  }

  return [
    if (titles.length > 1 && titles.every((title) => title.canBeVersion && title.type == titles.first.type))
      BatchAction(
        label: t('join_versions'),
        icon: AppIcons.versions,
        ask: () async {
          final isSure = await askQuestion(
            context,
            title: t('join_versions_question', {'count': titles.length}),
            detail: t('join_versions_detail'),
            answers: [(t('join_versions'), true), (t('cancel'), false)],
          );
          return !(isSure ?? false)
              ? null
              : (
                  run: (_) async {
                    await batches.joinVersions(titles);
                    return const BatchResult();
                  },
                  describe: (_) => t('joined_versions'),
                );
        },
      ),
    if (titles.every((title) => title.canRefresh))
      BatchAction(
        label: t('refresh'),
        icon: AppIcons.refresh,
        ask: () async {
          final kind = await chooseRefresh(context);
          return kind == null
              ? null
              : (run: (work) => batches.refresh(titles, kind, work: work), describe: (_) => t('refresh_started'));
        },
      ),
  ];
}

BatchAction _deleteAction(BuildContext context, List<BaseItemDto> titles) {
  final batches = SessionScope.of(context).batches;
  final areLists = titles.every((title) => const {BaseItemKind.playlist, BaseItemKind.boxSet}.contains(title.type));
  return BatchAction(
    label: t('delete'),
    icon: AppIcons.delete,
    ask: () async {
      final isSure = await askQuestion(
        context,
        title: plural('batch_delete_question', titles.length),
        detail: t(areLists ? 'batch_delete_detail_list' : 'batch_delete_detail'),
        // The remote starts on the first one, and this cannot be undone.
        answers: [(t('keep'), false), (t('delete'), true)],
      );
      return !(isSure ?? false)
          ? null
          : (run: (work) => batches.delete(titles, work: work), describe: (count) => plural('batch_deleted', count));
    },
  );
}

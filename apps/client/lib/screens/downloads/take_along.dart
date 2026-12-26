import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/dialog.dart';
import '../../components/option_menu.dart';
import '../../components/sheet.dart';
import '../../components/toasts.dart';
import '../../constants.dart';
import '../../download_words.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import 'offer_sheet.dart';

/// Whether the person in [session] may have [item] on this device. The server says it of titles alone, and of an album or
/// a season always no.
bool mayTakeAlong(Session session, BaseItemDto item) =>
    session.here != null &&
    session.profile.canDownload &&
    item.canTakeAlong &&
    (item.isHolder || (item.canDownload ?? true));

/// Takes [items] along on this device, several where people chose them in a list. Whoever has something to choose or to
/// know first is asked in a sheet, and otherwise one tap is enough. With [isAsked] they want to choose a quality for once.
/// Returns whether they are on their way then.
Future<bool> takeAlong(BuildContext context, List<BaseItemDto> items, {bool isAsked = false}) => switch (items) {
  [final only] when only.type == BaseItemKind.series => _chooseEpisodes(context, only, isAsked: isAsked),
  _ => _take(context, items, isAsked: isAsked),
};

/// Takes the files as they are on the server in the place of these [copies], for whoever got something else than they had
/// chosen.
Future<bool> takeOriginal(BuildContext context, List<BaseItemDto> copies) => _take(
  context,
  [
    ...{for (final copy in copies) copy.id: copy}.values,
  ],
  isAsked: false,
  quality: Quality.best,
  replacing: copies,
);

/// Takes [item] away from this device again, with all that was chosen with it, once somebody has said so twice. Where only
/// some [titles] of it were, it is those.
Future<void> removeFromHere(BuildContext context, BaseItemDto item, {List<BaseItemDto>? titles}) async {
  final here = SessionScope.of(context).here!;
  final isMeant = await confirm(
    context,
    question: t('download_remove_title', {'name': nameDownload(item)}),
    detail: t('download_remove_detail'),
    yes: t('remove'),
  );
  if (!isMeant) {
    return;
  }

  final own = [...here.wishes.where((wish) => wish.item.id == item.id)];
  if (own.isEmpty) {
    return here.removeTitles({
      for (final title in titles ?? [item]) title.id!,
    });
  }

  for (final wish in own) {
    await here.remove(wish);
  }
}

/// Of a series, those that come next, or one season.
Future<bool> _chooseEpisodes(BuildContext context, BaseItemDto series, {required bool isAsked}) async {
  final Session(:library, :here) = SessionScope.of(context);
  final logger = ServicesScope.of(context).logger;
  final hasNext = here!.wishes.any((wish) => wish.kind == DownloadKind.next && wish.item.id == series.id);
  final next = [
    // Who has them already may still want them in another quality.
    if (!hasNext || isAsked)
      Option<BaseItemDto?>(
        value: null,
        label: t('download_next', {'count': nextEpisodeCount}),
        detail: t('download_next_about'),
      ),
  ];
  Future<List<Option<BaseItemDto?>>> findSeasons() async {
    try {
      final seasons = await library.getSeasons(series.id!);
      return [
        ...next,
        for (final season in seasons)
          Option(
            value: season,
            label: season.name ?? '',
            detail: switch (season.childCount) {
              final int count => plural('episode_count', count),
              null => null,
            },
          ),
      ];
    } on Exception catch (error) {
      logger.debug('No seasons to take along: $error');
      return next;
    }
  }

  final chosen = await showOptions(context, title: t('download'), options: next, update: findSeasons());
  if (chosen == null || !context.mounted) {
    return false;
  }

  return _take(context, [chosen.value ?? series], isAsked: isAsked);
}

Future<bool> _take(
  BuildContext context,
  List<BaseItemDto> items, {
  required bool isAsked,
  Quality? quality,
  List<BaseItemDto> replacing = const [],
}) async {
  final session = SessionScope.of(context);
  final services = ServicesScope.of(context);
  final Session(:here, :profile, preferences: person) = session;
  final videos = quality ?? person.downloadQuality.value;
  final music = quality ?? person.musicDownloadQuality.value;
  // Whoever takes the same thing again begins with how it is here.
  final own = isAsked && items.length == 1 ? here!.qualityOf(items.single) : null;
  final draft = OfferDraft(
    here: here!,
    items: items,
    canShrink: profile.canShrink,
    logger: services.logger,
    videos: own ?? videos ?? Quality.best,
    music: own ?? music ?? Quality.best,
    replacing: replacing,
  );
  final hasToChoose = isAsked || draft.parts.any((part) => (part == OfferPart.music ? music : videos) == null);
  // A server that takes longer than a moment has time to be seen thinking.
  await draft.ask().timeout(offerPatience, onTimeout: () {});
  final isQuick = !hasToChoose && draft.offer != null && draft.error == null;
  if (isQuick && !draft.isWorthAsking && !_isLineHeld(services)) {
    return _add(services, draft);
  }

  return context.mounted &&
      (await Navigator.of(context).push(
            OverRoute<bool>(
              (_) => OfferSheet(
                draft,
                isAsked: hasToChoose,
                onAdd: ({required mayCost}) => _add(services, draft, mayCost: mayCost),
              ),
              from: context,
            ),
          ) ??
          false);
}

/// Whether nothing comes in here before somebody has allowed that.
bool _isLineHeld(Services services) => isLineCostly(services) && !services.preferences.downloadsMayCost.value;

Future<bool> _add(Services services, OfferDraft draft, {bool? mayCost}) async {
  final items = draft.items;
  final name = items.length == 1 ? nameDownload(draft.offer!.holder ?? items.single) : plural('titles', items.length);
  try {
    await draft.add(mayCost: mayCost);
    services.toasts.show(Toast(name, title: t('download_begins'), icon: AppIcons.download, subject: 'download'));
    unawaited(services.platform.titles?.askToShow());
    return true;
  } on NoRoomLeft {
    services.toasts.show(Toast(t('download_no_room'), title: name, icon: AppIcons.error, subject: 'download'));
    return false;
  }
}

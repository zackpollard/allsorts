import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'format.dart';
import 'i18n.dart';

/// `Harbour Lights S2 E4`, `Harbour Lights · Season 2`, or the name of anything else.
String nameDownload(BaseItemDto item) => switch (item.episodeCode) {
  final String code => '${item.seriesName ?? item.name ?? ''} $code',
  null when item.type == BaseItemKind.season => nameSeason(item),
  null => item.name ?? '',
};

String nameSeason(BaseItemDto season) => [?season.seriesName, ?season.name].join(' · ');

/// `2.5 of 4.1 GB · 6 min`. Of a copy that the server makes nobody knows the [total] for sure.
String describeProgress({required int received, required int total, required bool isGuess, Duration? left}) {
  return [
    isGuess ? t('download_about', {'size': formatSize(total)}) : describeShare(received, of: total),
    if (left != null) formatMinutes(left),
  ].join(' · ');
}

/// `2.5 of 4.1 GB`. The same unit is said once.
String describeShare(int part, {required int of}) {
  final (some, all) = (part == 0 ? '0' : formatSize(part), formatSize(of));
  final unit = all.substring(all.lastIndexOf(' '));
  return t('download_share', {
    'part': some.endsWith(unit) ? some.substring(0, some.length - unit.length) : some,
    'whole': all,
  });
}

/// What is in the way of a wish, or why it does not go on.
String? describeWaiting(DownloadWish wish, DownloadProgress progress) => switch (progress) {
  _ when wish.isPaused => t('download_paused'),
  (:final problem?, phase: FetchPhase.waiting || FetchPhase.failed, here: _, count: _, received: _, total: _) =>
    switch (problem) {
      FetchProblem.noNetwork => t('download_waits_network'),
      FetchProblem.costlyNetwork => t('download_waits_wifi'),
      FetchProblem.noRoom => t('download_no_room'),
      FetchProblem.placeGone => t('download_waits_card'),
      FetchProblem.serverAway => t('download_waits_server'),
      FetchProblem.tooLarge => t('download_too_large'),
      FetchProblem.notAllowed => t('download_not_allowed'),
      FetchProblem.gone => t('download_gone'),
      FetchProblem.changed => t('download_changed'),
    },
  (phase: FetchPhase.waiting, here: _, count: _, received: _, total: _, problem: _) => t('download_waits_turn'),
  _ => null,
};

/// Whether a title is here as a copy that the server has made of it.
bool isCopied(BaseItemDto title) => title.mediaSources.any((source) => TitleCopy.of(source) != null);

import 'package:jellyfin_api/jellyfin_api.dart';

import 'item_abilities.dart';

/// Everything someone is in the middle of, by when they last watched it: films and episodes they [started], and the
/// episodes that are [nextUp].
///
/// A series is there once, with the episode that was started before the one that is next. [watched] has the last
/// episode watched of each series, because an episode that is next does not say when that was.
List<BaseItemDto> keepWatching({
  required List<BaseItemDto> started,
  required List<BaseItemDto> nextUp,
  required List<BaseItemDto> watched,
}) {
  final seriesDates = {for (final episode in watched) ?episode.seriesId: episode.userData?.lastPlayedDate};
  final longAgo = DateTime.utc(0);
  final entries = <String, ({BaseItemDto item, DateTime date})>{};
  for (final list in [started, nextUp]) {
    // Both lists come newest first, so one without a date is about as old as the one before it.
    var before = longAgo;
    for (final item in list.where((item) => !item.isHolder)) {
      final date = _latest(item.userData?.lastPlayedDate, seriesDates[item.seriesId]) ?? before;
      entries.putIfAbsent(item.seriesId ?? item.id!, () => (item: item, date: date));
      before = date;
    }
  }

  final byDate = [...entries.values.indexed]
    ..sort((a, b) {
      final order = b.$2.date.compareTo(a.$2.date);
      return order == 0 ? a.$1.compareTo(b.$1) : order;
    });
  return [for (final (_, entry) in byDate) entry.item];
}

DateTime? _latest(DateTime? a, DateTime? b) => a == null || (b != null && b.isAfter(a)) ? b : a;

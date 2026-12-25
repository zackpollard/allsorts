import 'package:jellyfin_api/jellyfin_api.dart';

import '../library/item_facts.dart';
import 'download_wish.dart';
import 'person_downloads.dart';

/// What is here of one thing: a film, the episodes of a series, an album, a playlist or a book.
class HereGroup {
  HereGroup(this.item);

  final BaseItemDto item;

  /// What plays, in the order in which it was chosen.
  final titles = <BaseItemDto>[];
  int size = 0;

  /// Whether that is more than one title may be of it.
  bool get isHolder => titles.isEmpty || titles.first.id != item.id;

  /// Whether it is listened to or read, and not watched.
  bool get isHeard => switch (titles.first.type) {
    BaseItemKind.audio || BaseItemKind.audioBook || BaseItemKind.book => true,
    _ => false,
  };

  bool get isWatched => titles.every((title) => title.isPlayed);
}

/// All that is here for someone, by what it belongs to. What they chose last comes first.
List<HereGroup> groupTitles(PersonDownloads here) {
  final groups = <String, HereGroup>{};
  for (final wish in here.wishes.reversed) {
    for (final own in wish.titles) {
      final title = here.findHere(own);
      if (title == null) {
        continue;
      }

      final item = _findHolder(here, wish, title);
      final group = groups[item.id!] ??= HereGroup(item);
      if (group.titles.every((other) => other.id != title.id)) {
        group.titles.add(title);
        group.size += here.reportOf(own).received;
      }
    }
  }
  for (final group in groups.values) {
    if (group.item.type == BaseItemKind.series) {
      group.titles.sort(byNumber);
    }
  }
  return [...groups.values];
}

/// Episodes stand together under their series, however they were chosen. Everything else stands under what was.
BaseItemDto _findHolder(PersonDownloads here, DownloadWish wish, BaseItemDto title) => switch (title.seriesId) {
  final String id => here.find(id) ?? title.seriesCard,
  null => wish.kind == DownloadKind.whole ? here.find(wish.item.id!) ?? wish.item : title,
};

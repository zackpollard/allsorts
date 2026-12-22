import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/option_menu.dart';
import '../../i18n.dart';

/// Orders that music shares with films have the same names there, unless films call them watched.
String describeMusicSort(MusicSort sort) => switch (sort) {
  MusicSort.albumArtist => t('album_artist'),
  MusicSort.length => t('sort_runtime'),
  MusicSort.played => t('sort_heard'),
  MusicSort.plays => t('sort_most_heard'),
  _ => t('sort_${sort.name}'),
};

/// Choosing the order in force again turns it around. Returns null when dismissed.
Future<MusicQuery?> chooseMusicSort(BuildContext context, MusicQuery query) async {
  final choice = await showOptions(
    context,
    title: t('sort'),
    selected: query.sort,
    options: [
      for (final sort in query.kind.sorts)
        Option(
          value: sort,
          label: describeMusicSort(sort),
          detail: sort == query.sort && sort != MusicSort.random ? t('sort_turn') : null,
        ),
    ],
  );
  return choice == null
      ? null
      : query.copyWith(sort: choice.value, isReversed: choice.value == query.sort && !query.isReversed);
}

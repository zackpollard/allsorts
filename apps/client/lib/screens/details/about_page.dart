import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/reading_page.dart';
import '../../components/room_text.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../theme.dart';

/// Whether there is more to say about an item than its page does.
bool hasAbout(BaseItemDto item) => _tell(item).isNotEmpty;

/// The whole story of an item, and everything else the server knows about it.
void openAbout(BuildContext context, BaseItemDto item) => openReadingPage(
  context,
  title: item.name ?? '',
  children: _tell(item, hasRatings: RoomText.isLarge(context)),
);

/// With large texts it [hasRatings], which are on the page of the item otherwise.
List<Widget> _tell(BaseItemDto item, {bool hasRatings = false}) {
  final facts = [
    ..._describe(item),
    if (hasRatings && describeRatings(item).isNotEmpty)
      (label: t('about_ratings'), value: [for (final rating in describeRatings(item)) rating.text].join(' · ')),
  ];
  return [
    if (item.taglines.firstOrNull case final String tagline when tagline.isNotEmpty)
      Text(tagline, style: TextStyles.heading.copyWith(color: Palette.textMuted)),
    if (item.overview case final String overview when overview.isNotEmpty) Text(overview, style: TextStyles.body),
    if (facts.isNotEmpty) FactList(facts: facts),
  ];
}

List<Fact> _describe(BaseItemDto item) {
  String? names(PersonKind kind) => item.namesOf(kind).join(', ');
  final facts = {
    t('about_original_title'): item.originalTitle == item.name ? null : item.originalTitle,
    t('about_released'): switch (item.premiereDate) {
      final DateTime date => formatDate(date),
      _ => null,
    },
    t('about_airs'): _describeAiring(item),
    t('about_directors'): names(PersonKind.director),
    t('about_writers'): names(PersonKind.writer),
    t('about_creators'): names(PersonKind.creator),
    t('about_composers'): names(PersonKind.composer),
    t('about_genres'): item.genres.join(', '),
    t('about_studios'): item.studios.map((studio) => studio.name).nonNulls.join(', '),
    t('about_countries'): item.productionLocations.join(', '),
    t('about_tags'): item.tags.join(', '),
    t('about_trailer'): _describeTrailer(item),
  };
  return [
    for (final MapEntry(:key, :value) in facts.entries)
      if (value != null && value.isNotEmpty) (label: key, value: value),
  ];
}

const _weekdays = [
  DayOfWeek.monday,
  DayOfWeek.tuesday,
  DayOfWeek.wednesday,
  DayOfWeek.thursday,
  DayOfWeek.friday,
  DayOfWeek.saturday,
  DayOfWeek.sunday,
];

String? _describeAiring(BaseItemDto item) {
  if (item.status != 'Continuing' || item.airDays.isEmpty) {
    return null;
  }

  final days = item.airDays.map((day) => t('weekday_${_weekdays.indexOf(day) + 1}')).join(', ');
  return [days, ?item.airTime].join(' · ');
}

/// Trailers elsewhere are pages of YouTube, which open in a browser and not in a player.
String? _describeTrailer(BaseItemDto item) {
  final link = item.remoteTrailers.map((trailer) => trailer.url).nonNulls.firstOrNull;
  if (link == null || item.hasTrailer) {
    return null;
  }

  final address = item.youTubeTrailer?.shortAddress ?? link.replaceFirst(RegExp(r'^https?://(www\.)?'), '');
  return t('about_trailer_elsewhere', {'address': address});
}

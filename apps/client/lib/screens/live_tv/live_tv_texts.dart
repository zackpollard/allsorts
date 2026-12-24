import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../format.dart';
import '../../i18n.dart';

String describeProgrammes(ProgrammeShelf shelf) => switch (shelf) {
  ProgrammeShelf.onNow => t('on_now'),
  ProgrammeShelf.series => t('series'),
  ProgrammeShelf.movies => t('films'),
  ProgrammeShelf.sports => t('sport'),
  ProgrammeShelf.kids => t('for_children'),
  ProgrammeShelf.news => t('news'),
};

/// `20:15 – 21:00`.
String formatSpan(DateTime start, DateTime end) => '${formatTime(start.toLocal())} – ${formatTime(end.toLocal())}';

/// The start of the day something is on, by the calendar here.
DateTime dayOf(DateTime time) {
  final local = time.toLocal();
  return DateTime(local.year, local.month, local.day);
}

/// The one thing worth knowing about a showing, if the person wants to know it.
String? badgeOf(Programme programme, GuideSettings settings) => switch (programme) {
  Programme(isLive: true) when settings.isLiveShown.value => t('live'),
  Programme(isPremiere: true) when settings.isPremiereShown.value => t('premiere'),
  Programme(isSeries: true, isRepeat: false) when settings.isNewShown.value => t('new'),
  Programme(isRepeat: true) when settings.isRepeatShown.value => t('rerun'),
  _ => null,
};

/// `4   Meridian`.
String describeChannel(BaseItemDto channel) => [?channel.channelNumber, channel.name ?? ''].join('   ');

/// `S2 E5 · The storm`, or as much of it as is known.
String? episodeOf(Programme programme) {
  final facts = [?programme.episodeCode, ?programme.episodeTitle].where((fact) => fact.isNotEmpty);
  return facts.isEmpty ? null : facts.join(' · ');
}

/// What will be recorded of it, in a word or two.
String? describePlan(Programme programme, {required DateTime now}) => switch (programme.plan) {
  _ when programme.isRecordingAt(now) => t('recording_now'),
  RecordingPlan.single || RecordingPlan.series => t('recording_will'),
  RecordingPlan.skipped => t('recording_skipped'),
  RecordingPlan.none => null,
};

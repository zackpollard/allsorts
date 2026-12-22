import 'package:jellyfin_api/jellyfin_api.dart';

import '../library/artwork.dart';
import '../library/item_facts.dart';

/// What a programme is about. The first one that fits counts.
enum ProgrammeKind { kids, sports, news, movie, other }

/// What is planned for a programme.
enum RecordingPlan {
  none,

  /// Only this showing.
  single,

  /// This showing, because of a rule for the whole series.
  series,

  /// There is a rule for the series, but this showing is left out: a repeat, or one that was cancelled.
  skipped,
}

/// One showing of a programme, with only what a grid of thousands of them needs.
class Programme {
  const Programme({
    required this.id,
    required this.channelId,
    required this.name,
    required this.start,
    required this.end,
    this.channelName,
    this.channelLogo,
    this.episodeTitle,
    this.episodeCode,
    this.kind = ProgrammeKind.other,
    this.isSeries = false,
    this.isLive = false,
    this.isPremiere = false,
    this.isRepeat = false,
    this.isHd = false,
    this.isRecording = false,
    this.timerId,
    this.seriesTimerId,
  });

  /// Null for an entry without usable times. Guides from the internet have those.
  static Programme? of(BaseItemDto item) {
    final start = item.startDate;
    final end = item.endDate;
    if (item.id == null || start == null || end == null || !end.isAfter(start)) {
      return null;
    }

    return Programme(
      id: item.id!,
      channelId: item.channelId ?? '',
      name: item.name ?? '',
      start: start,
      end: end,
      channelName: item.channelName,
      channelLogo: item.channelLogo,
      episodeTitle: item.episodeTitle,
      episodeCode: item.episodeCode,
      kind: switch (item) {
        BaseItemDto(isKids: true) => ProgrammeKind.kids,
        BaseItemDto(isSports: true) => ProgrammeKind.sports,
        BaseItemDto(isNews: true) => ProgrammeKind.news,
        BaseItemDto(isMovie: true) => ProgrammeKind.movie,
        _ => ProgrammeKind.other,
      },
      isSeries: item.isSeries ?? false,
      isLive: item.isLive ?? false,
      isPremiere: item.isPremiere ?? false,
      isRepeat: item.isRepeat ?? false,
      isHd: item.isHD ?? false,
      isRecording: item.status == RecordingStatus.inProgress.value,
      timerId: item.timerId,
      seriesTimerId: item.seriesTimerId,
    );
  }

  /// The programme a timer will record. The timer is right where they differ. Null when it has no times.
  static Programme? ofTimer(TimerInfoDto timer) => Programme.of(
    BaseItemDto({
      ...?timer.programInfo?.json,
      'Id': timer.programId ?? timer.id,
      'Name': ?timer.name,
      'ChannelId': ?timer.channelId,
      'ChannelName': ?timer.channelName,
      'ChannelPrimaryImageTag': ?timer.channelPrimaryImageTag,
      'Type': BaseItemKind.program.value,
      'StartDate': ?timer.json['StartDate'],
      'EndDate': ?timer.json['EndDate'],
      'TimerId': timer.id,
      'SeriesTimerId': timer.seriesTimerId,
      'Status': timer.status?.value,
    }),
  );

  final String id;
  final String channelId;
  final String name;
  final DateTime start;
  final DateTime end;

  /// Left out where the channel is clear, as in the guide.
  final String? channelName;
  final Artwork? channelLogo;
  final String? episodeTitle;
  final String? episodeCode;
  final ProgrammeKind kind;
  final bool isSeries;

  /// Broadcast as it happens. Says nothing about whether it is on now.
  final bool isLive;
  final bool isPremiere;
  final bool isRepeat;
  final bool isHd;

  /// The server has said that it is being recorded. See [isRecordingAt].
  final bool isRecording;
  final String? timerId;
  final String? seriesTimerId;

  RecordingPlan get plan => switch ((timerId, seriesTimerId)) {
    (null, null) => RecordingPlan.none,
    (_, null) => RecordingPlan.single,
    (null, _) => RecordingPlan.skipped,
    _ => RecordingPlan.series,
  };

  bool isOnAt(DateTime time) => !start.isAfter(time) && end.isAfter(time);

  bool isOverAt(DateTime time) => !end.isAfter(time);

  /// Nobody is told when a recording begins, so whatever is planned counts as running from the moment it is on.
  bool isRecordingAt(DateTime time) => isRecording || (timerId != null && isOnAt(time));

  /// How far it has got, from 0 to 1.
  double progressAt(DateTime time) =>
      (time.difference(start).inMilliseconds / end.difference(start).inMilliseconds).clamp(0, 1);
}

import 'package:jellyfin_api/jellyfin_api.dart';

import 'playback.dart';

/// When a broadcast begins and ends.
typedef ProgrammeTimes = ({DateTime start, DateTime end});

/// The time a timeline covers, counted from the start of the video. For a broadcast that is as long as the
/// programme takes, whatever there is of it so far.
class TimelineSpan {
  const TimelineSpan({this.start = Duration.zero, required this.end});

  /// Of the video that plays. [programme] is the one the picture belongs to, and is only needed for a channel.
  factory TimelineSpan.of(Playback playback, {required DateTime now, ProgrammeTimes? programme}) {
    final state = playback.state.value;
    final reach = playback.reach.value;
    if (!state.isGrowing) {
      return TimelineSpan(end: state.duration);
    }

    final times = programme ?? (state.isLive ? null : _timesOf(state.item));
    // Of a channel that is still opening, it is known all the same how far the programme is.
    if (times == null || !playback.isComingIn || (reach == Duration.zero && !state.isLive)) {
      return TimelineSpan(end: reach);
    }

    // When the video was started, which may have been before or during the programme. At first the server is still
    // handing over what it recorded before, so there is less than there will be in a moment.
    final latest = now.subtract(reach);
    final createdAt = state.isLive ? null : state.item?.dateCreated;
    // The server says the year 1 when it does not know.
    final isKnown = createdAt != null && createdAt.year > 1;
    final startedAt = isKnown && createdAt.isBefore(latest) ? createdAt : latest;
    final end = times.end.difference(startedAt);
    return state.isLive
        ? TimelineSpan(start: times.start.difference(startedAt), end: end)
        // What a recording missed at first never comes. The end may move, when a programme runs late.
        : TimelineSpan(end: end > reach ? end : reach);
  }

  static ProgrammeTimes? _timesOf(BaseItemDto? item) => switch (item) {
    BaseItemDto(startDate: final DateTime start, endDate: final DateTime end) => (start: start, end: end),
    _ => null,
  };

  final Duration start;
  final Duration end;

  Duration get length => end - start;

  /// How far along the line something is, from 0 to 1.
  double shareOf(Duration position) {
    return length <= Duration.zero ? 0 : ((position - start).inMilliseconds / length.inMilliseconds).clamp(0, 1);
  }

  /// What is at [share] of the line. That can be a time that there is no video of.
  Duration placeAt(double share) => start + length * share;
}

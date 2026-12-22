import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import 'playback.dart';

const _unknownLanguage = 'und';

/// The version of [next] that matches the one that was playing, such as "4K". Null when there is no choice.
MediaSourceInfo? findSameVersion(MediaSourceInfo? previous, BaseItemDto next) {
  final name = previous?.name;
  return name == null || next.mediaSources.length < 2
      ? null
      : next.mediaSources.where((source) => source.name == name).firstOrNull;
}

/// The version an item stands for. The server lists the one watched last first, but the item's
/// own position belongs to the version with the item's own ID.
MediaSourceInfo? findOwnVersion(BaseItemDto item) {
  // What is being broadcast only has a stand-in until the server opens it. Naming that gets no stream at all.
  final sources = item.mediaSources.where((source) => source.type != MediaSourceType.placeholder);
  return sources.where((source) => source.id == item.id).firstOrNull ?? sources.firstOrNull;
}

/// Finds in [next] what was playing in [previous], so that a choice made once holds for a whole series.
/// Whatever has no counterpart is left to the server.
TrackChoice carryTracks({
  required PlaybackState previous,
  required MediaSourceInfo next,
  bool isAudioKept = true,
  bool areSubtitlesKept = true,
}) {
  int? find(List<MediaStream> before, int? index) =>
      _findAlike(before, [...next.mediaStreams.where((stream) => stream.type == before.firstOrNull?.type)], index);

  // Nothing says that someone wants no subtitles when there were none to choose from.
  final subtitles = previous.subtitleStreams;
  final isOff = previous.subtitleIndex == null && subtitles.isNotEmpty;
  return TrackChoice(
    sourceId: next.id,
    audioIndex: isAudioKept ? find(previous.audioStreams, previous.audioIndex) : null,
    subtitleIndex: areSubtitlesKept ? (isOff ? noSubtitles : find(subtitles, previous.subtitleIndex)) : null,
    secondSubtitleIndex: areSubtitlesKept ? find(subtitles, previous.secondSubtitleIndex) : null,
  );
}

/// The new number of a track after the server read the same file again. Files beside the video come
/// first, so each one that is added or removed renumbers the rest.
int? findRenumbered(int? index, {required MediaSourceInfo before, required MediaSourceInfo after}) {
  final track = before.mediaStreams.where((stream) => stream.index == index).firstOrNull;
  if (track == null) {
    return null;
  }

  bool isInside(MediaStream stream) => !(stream.isExternal ?? false);
  if (!isInside(track)) {
    return after.mediaStreams
        .where((stream) => stream.path == track.path && stream.displayTitle == track.displayTitle)
        .firstOrNull
        ?.index;
  }

  final place = before.mediaStreams.where(isInside).toList().indexWhere((stream) => stream.index == index);
  return after.mediaStreams.where(isInside).elementAtOrNull(place)?.index;
}

int? _findAlike(List<MediaStream> before, List<MediaStream> after, int? index) {
  final place = before.indexWhere((stream) => stream.index == index);
  if (place < 0) {
    return null;
  }

  final wanted = before[place];
  int? best;
  var bestScore = 0;
  for (final (otherPlace, other) in after.indexed) {
    final isSameLanguage =
        wanted.language != null && wanted.language != _unknownLanguage && wanted.language == other.language;
    final isSameTitle = wanted.displayTitle != null && wanted.displayTitle == other.displayTitle;
    if (!isSameLanguage && !isSameTitle) {
      // Whatever else is the same, it is not the same kind of track.
      continue;
    }

    final score = [
      if (wanted.codec == other.codec) 1,
      if (place == otherPlace) 1,
      if (isSameTitle) 2,
      if (isSameLanguage) 2,
    ].fold(0, (sum, points) => sum + points);
    if (score > bestScore) {
      bestScore = score;
      best = other.index;
    }
  }
  return best;
}

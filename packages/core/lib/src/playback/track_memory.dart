import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../language/language_codes.dart';
import 'playback.dart';

/// What tells a track from the others in another file as well, where its number means nothing.
class TrackTraits {
  const TrackTraits({this.language, this.title, this.codec, required this.place});

  TrackTraits.of(MediaStream stream, {required this.place})
    : language = stream.language,
      title = stream.displayTitle,
      codec = stream.codec;

  static TrackTraits? fromJson(Object? json) => switch (json) {
    {'place': final int place} => TrackTraits(
      language: _readText(json['language']),
      title: _readText(json['title']),
      codec: _readText(json['codec']),
      place: place,
    ),
    _ => null,
  };

  static String? _readText(Object? json) => json is String ? json : null;

  final String? language;
  final String? title;
  final String? codec;

  /// Among the tracks of its kind.
  final int place;

  Map<String, Object?> toJson() => {'language': ?language, 'title': ?title, 'codec': ?codec, 'place': place};
}

/// What someone chose by hand, such as while watching a series. Null for what they left alone.
class SeriesTracks {
  const SeriesTracks({this.audio, this.subtitle, this.secondSubtitle, this.areSubtitlesOff = false});

  static SeriesTracks fromJson(Map<String, Object?> json) => SeriesTracks(
    audio: TrackTraits.fromJson(json['audio']),
    subtitle: TrackTraits.fromJson(json['subtitle']),
    secondSubtitle: TrackTraits.fromJson(json['second_subtitle']),
    areSubtitlesOff: json['subtitle'] == false,
  );

  final TrackTraits? audio;
  final TrackTraits? subtitle;
  final TrackTraits? secondSubtitle;
  final bool areSubtitlesOff;

  Map<String, Object?> toJson() => {
    'audio': ?audio?.toJson(),
    'subtitle': ?(areSubtitlesOff ? false : subtitle?.toJson()),
    'second_subtitle': ?secondSubtitle?.toJson(),
  };

  /// [index] is one of the audio tracks of [source].
  SeriesTracks withAudio(int index, MediaSourceInfo source) => SeriesTracks(
    audio: _describe(source, MediaStreamType.audio, index) ?? audio,
    subtitle: subtitle,
    secondSubtitle: secondSubtitle,
    areSubtitlesOff: areSubtitlesOff,
  );

  /// [index] is negative when the subtitles were turned off.
  SeriesTracks withSubtitles(int index, MediaSourceInfo source, {int? second}) => SeriesTracks(
    audio: audio,
    subtitle: _describe(source, MediaStreamType.subtitle, index),
    secondSubtitle: _describe(source, MediaStreamType.subtitle, second),
    areSubtitlesOff: index < 0,
  );

  /// With what [other] has where nothing was chosen here.
  SeriesTracks or(SeriesTracks other) {
    final SeriesTracks(:subtitle, :secondSubtitle, :areSubtitlesOff) = this.subtitle == null && !this.areSubtitlesOff
        ? other
        : this;
    return SeriesTracks(
      audio: audio ?? other.audio,
      subtitle: subtitle,
      secondSubtitle: secondSubtitle,
      areSubtitlesOff: areSubtitlesOff,
    );
  }

  /// The same choice in another file. Whatever has no counterpart there is null.
  TrackChoice findIn(MediaSourceInfo source) => TrackChoice(
    audioIndex: _findAlike(audio, _tracksOf(source, MediaStreamType.audio)),
    subtitleIndex: areSubtitlesOff ? noSubtitles : _findAlike(subtitle, _tracksOf(source, MediaStreamType.subtitle)),
    secondSubtitleIndex: _findAlike(secondSubtitle, _tracksOf(source, MediaStreamType.subtitle)),
  );
}

List<MediaStream> _tracksOf(MediaSourceInfo source, MediaStreamType type) => [
  ...source.mediaStreams.where((stream) => stream.type == type),
];

TrackTraits? _describe(MediaSourceInfo source, MediaStreamType type, int? index) {
  final tracks = _tracksOf(source, type);
  final place = tracks.indexWhere((stream) => stream.index == index);
  return place < 0 ? null : TrackTraits.of(tracks[place], place: place);
}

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
  int? find(MediaStreamType type, int? index) =>
      _findAlike(_describe(previous.source!, type, index), _tracksOf(next, type));

  // Nothing says that someone wants no subtitles when there were none to choose from.
  final isOff = previous.subtitleIndex == null && previous.subtitleStreams.isNotEmpty;
  return TrackChoice(
    sourceId: next.id,
    audioIndex: isAudioKept ? find(MediaStreamType.audio, previous.audioIndex) : null,
    subtitleIndex: switch (areSubtitlesKept) {
      false => null,
      true => isOff ? noSubtitles : find(MediaStreamType.subtitle, previous.subtitleIndex),
    },
    secondSubtitleIndex: areSubtitlesKept ? find(MediaStreamType.subtitle, previous.secondSubtitleIndex) : null,
  );
}

/// The order to choose from: tracks in one of [languages] first, because a film can have thirty of them.
List<MediaStream> sortTracks(List<MediaStream> tracks, {required Iterable<String?> languages}) {
  final own = {for (final language in languages) ?shortLanguage(language)};
  bool isOwn(MediaStream track) => own.contains(shortLanguage(track.language));
  return [...tracks.where(isOwn), ...tracks.where((track) => !isOwn(track))];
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

int? _findAlike(TrackTraits? wanted, List<MediaStream> tracks) {
  if (wanted == null) {
    return null;
  }

  final TrackTraits(:title, :codec, :place) = wanted;
  final language = shortLanguage(wanted.language);
  int? best;
  var bestScore = 0;
  for (final (otherPlace, other) in tracks.indexed) {
    final isSameLanguage = language != null && language == shortLanguage(other.language);
    final isSameTitle = title != null && title == other.displayTitle;
    if (!isSameLanguage && !isSameTitle) {
      // Whatever else is the same, it is not the same kind of track.
      continue;
    }

    final score = [
      if (codec == other.codec) 1,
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

import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../language/language_codes.dart';
import '../library/item_facts.dart';

/// Someone talking over the film, or only a part of its sound, as far as names tell.
final _notTheFilm = RegExp(
  r'comm?ent|komment|descri|deskri|beschrij|beschreib|hörfilm|narrat|blind|isolated|karaoke|\b(?:ad|dvs|score)\b',
  caseSensitive: false,
);

/// The track to start with instead of the server's own choice, where that has to be converted: one in the same language
/// with as much of the surround sound. Null when there is none, or no need for one.
///
/// Of tracks without surround sound too many are somebody's commentary that nobody marked as such.
int? findUntouchedSound(
  MediaSourceInfo version, {
  required bool Function(MediaStream audio) isPlayedAsIs,
  required int maxChannels,
}) {
  final tracks = version.audioStreams;
  final given = tracks.where((audio) => audio.index == version.defaultAudioStreamIndex).firstOrNull;
  final language = shortLanguage(given?.language);
  final channels = min(given?.channels ?? 0, maxChannels);
  if (given == null || language == null || channels <= stereoChannels || isPlayedAsIs(given)) {
    return null;
  }

  bool isWhole(MediaStream audio) => (audio.channels ?? 0) >= channels;
  bool isTheFilm(MediaStream audio) => ![audio.title, audio.comment].nonNulls.any(_notTheFilm.hasMatch);
  return tracks
      .where((audio) => shortLanguage(audio.language) == language && isWhole(audio) && !(audio.isExternal ?? false))
      .where((audio) => isTheFilm(audio) && isPlayedAsIs(audio))
      .firstOrNull
      ?.index;
}

/// The version to start with instead of the item's own, where the server would have to convert that picture: the
/// largest of the same film that this device shows as it is. Null when there is none, or no need for one.
///
/// Whoever stopped somewhere goes on in the version they were watching. The server puts that one first.
MediaSourceInfo? findUntouchedVersion(BaseItemDto item, {required bool Function(MediaSourceInfo version) isShownAsIs}) {
  final own = item.mediaSources.firstOrNull;
  if (own == null || own.id != item.id || item.resumePosition > Duration.zero || isShownAsIs(own)) {
    return null;
  }

  // A director's cut is another film.
  bool isSameCut(MediaSourceInfo other) =>
      ((other.runTimeTicks ?? 0) - (own.runTimeTicks ?? 0)).abs() <= sameCutLimit.inTicks;
  return item.mediaSources
      .skip(1)
      .where((other) => other.type != MediaSourceType.placeholder && other.video3DFormat == own.video3DFormat)
      .where((other) => isSameCut(other) && isShownAsIs(other))
      .firstOrNull;
}

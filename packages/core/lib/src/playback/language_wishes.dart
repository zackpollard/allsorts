import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../language/language_codes.dart';
import '../library/item_facts.dart';
import 'untouched.dart';
import 'viewing_settings.dart';

/// The languages someone wants to hear or read, the best one first. None when they have no preference, or want the
/// one a film was made in, which only the server knows. [others] are for when the first is missing.
List<String> listWishes(String? first, {Iterable<String?> others = const []}) {
  final wanted = first == originalLanguage ? null : shortLanguage(first);
  return wanted == null
      ? const []
      : [
          ...{wanted, ...others.map(shortLanguage).nonNulls},
        ];
}

/// Whether [after] has a language that someone wants more than any of those in [before].
bool isBetterServed(List<String> wishes, {required List<MediaStream> before, required List<MediaStream> after}) {
  int findBest(List<MediaStream> tracks) {
    final best = wishes.indexWhere((wish) => _inLanguage(tracks, wish).isNotEmpty);
    return best < 0 ? wishes.length : best;
  }

  return findBest(after) < findBest(before);
}

/// The sound to start with where the first of [wishes] is missing. Null when it is not, or when there is none of the
/// others either: then the server knows best.
int? findWishedSound(MediaSourceInfo version, {required List<String> wishes}) {
  final tracks = version.audioStreams;
  if (wishes.isEmpty || _inLanguage(tracks, wishes.first).isNotEmpty) {
    return null;
  }

  return (_findWished(tracks.where(isTheFilm), wishes) ?? _findWished(tracks, wishes))?.index;
}

/// The same for subtitles: what the server would turn on by its own rules if it knew all of [wishes], and which sound
/// is [heard]. Negative for none, and null where its own choice stands.
int? findWishedSubtitles(
  MediaSourceInfo version, {
  required List<String> wishes,
  required SubtitleChoice mode,
  required int? heard,
}) {
  String? findLanguage(List<MediaStream> tracks, int? index) =>
      shortLanguage(tracks.where((track) => track.index == index).firstOrNull?.language);
  final all = version.subtitleStreams;
  final spoken = findLanguage(version.audioStreams, heard);
  final isHeardAsExpected = spoken == findLanguage(version.audioStreams, version.defaultAudioStreamIndex);
  final isFirstShown = findLanguage(all, version.defaultSubtitleStreamIndex) == wishes.firstOrNull;
  if (wishes.isEmpty || (isHeardAsExpected && isFirstShown)) {
    return null;
  }

  // Signs and words of another language, for someone who understands the rest.
  MediaStream? findForced() {
    final forced = all.where(_isForced);
    return _findWished(forced, wishes) ?? _findFirst(_inLanguage(forced, null));
  }

  final found = switch (mode) {
    SubtitleChoice.none => null,
    SubtitleChoice.onlyForced => findForced(),
    SubtitleChoice.always => _findWished(all.where((track) => !_isForced(track)), wishes) ?? findForced(),
    // Nobody reads a language they want less than the one they hear.
    SubtitleChoice.smart =>
      _findWished(all, wishes.takeWhile((wish) => wish != spoken)) ?? (wishes.contains(spoken) ? findForced() : null),
    SubtitleChoice.standard => _findWished(_findMarked(all), wishes),
  };
  return found?.index ?? (mode == SubtitleChoice.standard ? null : noSubtitles);
}

/// Those that come first because of what the file says about them, whatever their language.
Iterable<MediaStream> _findMarked(List<MediaStream> all) {
  final most = all.map(_countMarks).fold(0, max);
  return all.where((track) => _countMarks(track) == most && (most > 0 || _isForced(track)));
}

MediaStream? _findWished(Iterable<MediaStream> tracks, Iterable<String> wishes) =>
    wishes.map((wish) => _findFirst(_inLanguage(tracks, wish))).nonNulls.firstOrNull;

/// Of the same language, those that show or say everything come first.
MediaStream? _findFirst(Iterable<MediaStream> tracks) {
  int weigh(MediaStream track) => _countMarks(track) * 2 + (_isForced(track) ? 0 : 1);
  return tracks.fold(null, (best, track) => best == null || weigh(track) > weigh(best) ? track : best);
}

/// For the server a file beside the video counts more than what is marked as the one to start with.
int _countMarks(MediaStream track) => (track.isExternal ?? false ? 2 : 0) + (track.isDefault ?? false ? 1 : 0);

bool _isForced(MediaStream track) => track.isForced ?? false;

/// Null for those that do not say.
Iterable<MediaStream> _inLanguage(Iterable<MediaStream> tracks, String? language) =>
    tracks.where((track) => shortLanguage(track.language) == language);

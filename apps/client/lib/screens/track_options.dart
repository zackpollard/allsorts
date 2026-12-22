import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/option_menu.dart';
import '../i18n.dart';
import '../scope.dart';

/// Audio tracks or subtitles to choose from. The languages of this person and the one that is [selected] come first.
/// Says which ones the server has to convert, unless [isElsewhere] and nobody knows what that device plays.
List<Option<int>> trackOptions(
  Session session,
  List<MediaStream> tracks, {
  required int? selected,
  bool isElsewhere = false,
}) => [
  for (final track in sortTracks(
    tracks,
    languages: [
      session.profile.audioLanguage.value,
      session.profile.subtitleLanguage.value,
      for (final others in [session.preferences.otherAudioLanguages, session.preferences.otherSubtitleLanguages])
        ...others.map((language) => language.value),
      reading.value.language.language,
      tracks.where((track) => track.index == selected).firstOrNull?.language,
    ],
  ))
    Option(
      value: track.index!,
      label: track.displayTitle ?? track.language ?? '${track.index}',
      detail: isElsewhere || !session.player.playback.isConverted(track)
          ? null
          : t(track.type == MediaStreamType.subtitle ? 'info_picture_converted' : 'music_converted'),
    ),
];

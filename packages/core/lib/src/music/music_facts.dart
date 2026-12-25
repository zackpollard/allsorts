import 'package:jellyfin_api/jellyfin_api.dart';

import '../library/item_facts.dart';

/// What has a picture, and can be listened to all the same.
const shownKinds = {
  BaseItemKind.movie,
  BaseItemKind.episode,
  BaseItemKind.video,
  BaseItemKind.musicVideo,
  BaseItemKind.recording,
  BaseItemKind.tvChannel,
};

extension MusicFacts on BaseItemDto {
  bool get isSong => type == BaseItemKind.audio;

  /// A song, or something that holds songs.
  bool get isMusic => switch (type) {
    BaseItemKind.audio || BaseItemKind.musicAlbum || BaseItemKind.musicArtist || BaseItemKind.musicGenre => true,
    BaseItemKind.playlist => isHeard,
    _ => false,
  };

  /// Is only listened to, so it plays on while other things are on screen. Audiobooks are too.
  bool get isHeard => mediaType == MediaType.audio;

  /// The same title, of which only the sound is to be played, such as for someone who drives. Whoever asks whether it
  /// [isHeard] takes it for music from then on.
  BaseItemDto get asSound => isHeard ? this : BaseItemDto({...json, 'MediaType': MediaType.audio.value});

  /// What it is from, and when that came out. An audiobook in one file is called what its folder is called, which says
  /// nothing new.
  String get albumLine => [
    if (album case final String album when album != name || isSong) album,
    if (productionYear case final int year) '$year',
  ].join(' · ');

  /// With its picture again, once somebody may look.
  BaseItemDto get asVideo => isSoundAlone ? BaseItemDto({...json, 'MediaType': MediaType.video.value}) : this;

  /// Whether this came from [asSound]. A radio channel has no picture to begin with.
  bool get isSoundAlone => isHeard && shownKinds.contains(type) && channelType != ChannelType.radio;

  /// What stands below its name where it plays, such as who sings or which episode it is. May be empty.
  String get playedLine => switch (type) {
    BaseItemKind.episode => _join([seriesName, episodeCode]),
    BaseItemKind.recording => _join([episodeCode, episodeTitle]),
    BaseItemKind.musicVideo => albumArtist ?? artists.firstOrNull ?? '',
    _ when isHeard => artistLine,
    _ => '',
  };

  static String _join(List<String?> facts) => facts.nonNulls.where((fact) => fact.isNotEmpty).join(' · ');

  /// Whose song or album it is. Empty when nobody is named.
  String get artistLine {
    final performers = isSong ? artists : [for (final artist in albumArtists) artist.name ?? ''];
    return performers.isEmpty ? albumArtist ?? '' : performers.join(', ');
  }

  /// The one to open for this song or album. Guests on a song come after its first artist.
  NameGuidPair? get mainArtist => albumArtists.firstOrNull ?? artistItems.firstOrNull;
}

/// The heading of each disc by its first track. Empty when there is only one disc.
Map<int, int> mapDiscs(List<BaseItemDto> tracks) {
  final discs = <int, int>{};
  for (final (index, track) in tracks.indexed) {
    final disc = track.parentIndexNumber ?? 1;
    if (index == 0 || disc != (tracks[index - 1].parentIndexNumber ?? 1)) {
      discs[index] = disc;
    }
  }
  return discs.length > 1 || (discs[0] ?? 1) > 1 ? discs : const {};
}

/// Whether the tracks need their artists named, because they are not simply the album's own.
bool hasGuests(BaseItemDto album, List<BaseItemDto> tracks) {
  final owners = {for (final artist in album.albumArtists) artist.id};
  return tracks.any((track) {
    final performers = {for (final artist in track.artistItems) artist.id};
    return performers.length != owners.length || !performers.containsAll(owners);
  });
}

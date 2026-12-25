import 'package:jellyfin_api/jellyfin_api.dart';

import 'item_facts.dart';

const _videos = {
  BaseItemKind.movie,
  BaseItemKind.episode,
  BaseItemKind.video,
  BaseItemKind.musicVideo,
  BaseItemKind.trailer,
  BaseItemKind.recording,
};
const _songs = {BaseItemKind.audio, BaseItemKind.audioBook};

/// Kinds that hold other things which play one after another.
const _holders = {
  BaseItemKind.series,
  BaseItemKind.season,
  BaseItemKind.boxSet,
  BaseItemKind.playlist,
  BaseItemKind.folder,
  BaseItemKind.musicAlbum,
  BaseItemKind.musicArtist,
  BaseItemKind.musicGenre,
  BaseItemKind.genre,
  BaseItemKind.studio,
  BaseItemKind.person,
};
const _libraries = {BaseItemKind.collectionFolder, BaseItemKind.userView};
const _playableLibraries = {
  CollectionType.movies,
  CollectionType.tvshows,
  CollectionType.music,
  CollectionType.musicvideos,
  CollectionType.homevideos,
};

/// Live TV, where nothing lasts long enough to keep.
const _broadcasts = {
  BaseItemKind.tvChannel,
  BaseItemKind.liveTvChannel,
  BaseItemKind.program,
  BaseItemKind.tvProgram,
  BaseItemKind.liveTvProgram,
};

/// What can be done with an item, by its kind. What the person may do is up to their profile.
extension ItemAbilities on BaseItemDto {
  bool isUnaired(DateTime now) => isMissing && (premiereDate?.isAfter(now) ?? false);

  /// Holds other things, so that playing it means playing those.
  bool get isHolder =>
      _holders.contains(type) || (_libraries.contains(type) && _playableLibraries.contains(collectionType));

  /// Channels are not here. Live TV has its own way of playing.
  bool get canPlay => isHolder || (_videos.contains(type) && !isMissing) || _songs.contains(type);

  bool get canMarkPlayed => switch (type) {
    BaseItemKind.series || BaseItemKind.season || BaseItemKind.boxSet || BaseItemKind.folder => true,
    BaseItemKind.audioBook || BaseItemKind.book => true,
    _ => _videos.contains(type) && !isMissing,
  };

  bool get canFavorite =>
      !_libraries.contains(type) && type != BaseItemKind.channel && !isProgramme && type != BaseItemKind.year;

  bool get canJoinPlaylist => switch (type) {
    BaseItemKind.genre || BaseItemKind.studio || BaseItemKind.person => false,
    _ => canPlay && !_libraries.contains(type) && !_broadcasts.contains(type) && !isRecordingNow,
  };

  bool get canJoinCollection => switch (type) {
    BaseItemKind.genre || BaseItemKind.musicGenre || BaseItemKind.studio || BaseItemKind.person => false,
    BaseItemKind.audio || BaseItemKind.photo || BaseItemKind.playlist || BaseItemKind.year => false,
    _ => type != null && !_libraries.contains(type) && !_broadcasts.contains(type) && !isRecordingNow,
  };

  /// Whether it can be kept on a device. Of a series, that is one season, or the episodes that come next. The server says
  /// of each title whether this person may, see [BaseItemDto.canDownload].
  bool get canTakeAlong => switch (type) {
    BaseItemKind.series || BaseItemKind.season || BaseItemKind.musicAlbum || BaseItemKind.playlist => true,
    BaseItemKind.trailer => false,
    BaseItemKind.recording => !isRecordingNow,
    _ => (_videos.contains(type) && !isMissing) || _songs.contains(type) || type == BaseItemKind.book,
  };

  /// Whether the server can have it as one of several versions of the same title.
  bool get canBeVersion =>
      const {BaseItemKind.movie, BaseItemKind.episode, BaseItemKind.musicVideo, BaseItemKind.video}.contains(type) &&
      !isMissing;

  /// Reading its information again makes sense for whatever is kept in a library.
  bool get canRefresh => type != null && !_broadcasts.contains(type) && !isRecordingNow;

  /// The server looks for subtitles for films and episodes alone.
  bool get canFindSubtitles =>
      (type == BaseItemKind.movie || type == BaseItemKind.episode) && !isMissing && mediaSources.isNotEmpty;

  bool get isInProgress => (userData?.playbackPositionTicks ?? 0) > 0;

  bool get isTvChannel => type == BaseItemKind.tvChannel || type == BaseItemKind.liveTvChannel;

  /// One showing of something on TV.
  bool get isProgramme => _broadcasts.contains(type) && !isTvChannel;

  /// A recording that is still being made. Finished ones are films and episodes like any other.
  bool get isRecordingNow => type == BaseItemKind.recording && status != RecordingStatus.completed.value;
}

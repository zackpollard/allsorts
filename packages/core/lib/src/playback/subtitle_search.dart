import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/library.dart';
import '../ports.dart';
import 'playback.dart';
import 'queue_player.dart';

/// Has the server look for subtitles elsewhere, and keep them with a video.
class SubtitleSearch {
  SubtitleSearch({
    required JellyfinClient client,
    required Library library,
    required QueuePlayer player,
    required Logger logger,
    required void Function() onAdded,
  }) : _client = client,
       _library = library,
       _player = player,
       _logger = logger,
       _onAdded = onAdded;

  final JellyfinClient _client;
  final Library _library;
  final QueuePlayer _player;
  final Logger _logger;
  final void Function() _onAdded;

  /// Where the next search starts, because one is rarely enough.
  String? lastLanguage;

  /// Those made for exactly this file come first. [language] is a code of three letters. Each version has subtitles
  /// of its own.
  Future<List<RemoteSubtitleInfo>> find(MediaSourceInfo version, String language) async {
    lastLanguage = language;
    final found = await _client.subtitle.searchRemoteSubtitles(itemId: version.id!, language: language);
    return [
      for (final isExact in [true, false]) ...found.where((result) => (result.isHashMatch ?? false) == isExact),
    ];
  }

  /// Has the server keep [found] with this version of the item, and shows it when that is what plays.
  /// Returns false when the server did not notice the new file in time.
  Future<bool> add(BaseItemDto item, MediaSourceInfo version, RemoteSubtitleInfo found) async {
    await _client.subtitle.downloadRemoteSubtitles(itemId: version.id!, subtitleId: found.id!);
    try {
      return await _waitForFile(item, version);
    } on Exception catch (error, stack) {
      _logger.error('Could not see whether the subtitles arrived', error, stack);
      return false;
    }
  }

  Future<bool> _waitForFile(BaseItemDto item, MediaSourceInfo version) async {
    final known = {for (final stream in version.mediaStreams) stream.path};
    for (var tries = 0; tries < subtitleArrivalTries; tries++) {
      await Future<void>.delayed(subtitleArrivalInterval);
      final fresh = await _library.getItem(item.id!);
      final added = fresh.mediaSources
          .where((source) => source.id == version.id)
          .expand((source) => source.mediaStreams)
          .where((stream) => stream.type == MediaStreamType.subtitle && !known.contains(stream.path))
          .firstOrNull;
      if (added == null) {
        continue;
      }

      _onAdded();
      final PlaybackState(:source, :phase) = _player.playback.state.value;
      if (source?.id == version.id && phase != PlaybackPhase.stopped) {
        _player.playback.updateItem(fresh);
        await _player.selectSubtitle(added.index);
      }
      return true;
    }
    return false;
  }
}

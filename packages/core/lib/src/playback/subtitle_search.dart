import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/library.dart';
import 'playback.dart';

/// Has the server look for subtitles elsewhere, for the video that plays.
class SubtitleSearch {
  const SubtitleSearch({required JellyfinClient client, required Library library, required Playback playback})
    : _client = client,
      _library = library,
      _playback = playback;

  final JellyfinClient _client;
  final Library _library;
  final Playback _playback;

  /// [language] is a code of three letters.
  Future<List<RemoteSubtitleInfo>> find(String language) =>
      _client.subtitle.searchRemoteSubtitles(itemId: _playback.state.value.source!.id!, language: language);

  /// Has the server keep [found] with the video, and shows it. Returns false when the server
  /// did not notice the new file in time.
  Future<bool> add(RemoteSubtitleInfo found) async {
    final PlaybackState(:item, :source, :subtitleStreams) = _playback.state.value;
    final known = {for (final stream in subtitleStreams) stream.path};
    await _client.subtitle.downloadRemoteSubtitles(itemId: source!.id!, subtitleId: found.id!);
    for (var tries = 0; tries < subtitleArrivalTries; tries++) {
      await Future<void>.delayed(subtitleArrivalInterval);
      if (_playback.state.value.source?.id != source.id) {
        return true;
      }

      final fresh = await _library.getItem(item!.id!);
      final added = fresh.mediaSources
          .where((other) => other.id == source.id)
          .expand((source) => source.mediaStreams)
          .where((stream) => stream.type == MediaStreamType.subtitle && !known.contains(stream.path))
          .firstOrNull;
      if (added != null && _playback.state.value.source?.id == source.id) {
        _playback.updateItem(fresh);
        await _playback.selectSubtitle(added.index);
        return true;
      }
    }
    return false;
  }
}

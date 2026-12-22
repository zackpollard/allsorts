import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/item_facts.dart';
import '../ports.dart';
import 'planner.dart';
import 'play_queue.dart';
import 'player.dart';

class PlaybackSnapshot {
  const PlaybackSnapshot({
    required this.itemId,
    required this.plan,
    required this.position,
    required this.isPaused,
    required this.audioIndex,
    required this.subtitleIndex,
    this.entryId,
    this.canSeek = true,
    this.isLeftEarly = false,
    this.volume = const PlaybackVolume(),
  });

  /// Of a stream that nobody watched.
  const PlaybackSnapshot.unused({required this.itemId, required this.plan})
    : entryId = null,
      position = Duration.zero,
      isPaused = false,
      audioIndex = null,
      subtitleIndex = null,
      canSeek = false,
      isLeftEarly = false,
      volume = const PlaybackVolume();

  final String itemId;

  /// Its place in the queue.
  final String? entryId;
  final PlaybackPlan plan;
  final Duration position;
  final bool isPaused;
  final int? audioIndex;
  final int? subtitleIndex;
  final bool canSeek;
  final PlaybackVolume volume;

  /// Stopped before the end of a video whose length the server does not know yet.
  final bool isLeftEarly;
}

/// Tells the server what is playing. Reports go out in order, and a failed one
/// never disturbs playback. `stop` also ends the server's conversion.
class PlaybackReporter {
  PlaybackReporter({
    required JellyfinClient client,
    required Logger logger,
    required PlayQueue queue,
    void Function()? onStopped,
  }) : _client = client,
       _logger = logger,
       _queue = queue,
       _onStopped = onStopped;

  final JellyfinClient _client;
  final Logger _logger;
  final PlayQueue _queue;
  final void Function()? _onStopped;

  /// The queue can be long, so it is sent only when it has changed.
  List<QueueEntry>? _sentEntries;
  Future<void> _last = Future.value();

  /// Completes when nothing is left to tell the server, also when it did not listen.
  Future<void> get isDone => _last;

  Future<void> start(PlaybackSnapshot snapshot) =>
      _enqueue(() => _client.session.reportPlaybackStart(body: PlaybackStartInfo(_mapProgress(snapshot).json)));

  Future<void> progress(PlaybackSnapshot snapshot) =>
      _enqueue(() => _client.session.reportPlaybackProgress(body: _mapProgress(snapshot)));

  Future<void> stop(PlaybackSnapshot snapshot) => _enqueue(() async {
    await _client.session.reportPlaybackStopped(body: _mapStop(snapshot));
    if (snapshot.isLeftEarly) {
      await _undoPlayed(snapshot.itemId);
    }
    _onStopped?.call();
  });

  /// The server takes any video without a length for watched as soon as it stops.
  Future<void> _undoPlayed(String itemId) async {
    final item = await _client.library.getItem(itemId: itemId);
    if (item.isPlayed) {
      await _client.userData.markUnplayedItem(itemId: itemId);
    }
  }

  /// Ends the conversion of a video that never started. Marked as failed, so the
  /// server leaves the watch history alone.
  Future<void> abandon(PlaybackSnapshot snapshot) =>
      _enqueue(() => _client.session.reportPlaybackStopped(body: _mapStop(snapshot, hasFailed: true)));

  PlaybackStopInfo _mapStop(PlaybackSnapshot snapshot, {bool? hasFailed}) => PlaybackStopInfo.of(
    itemId: snapshot.itemId,
    playlistItemId: snapshot.entryId,
    mediaSourceId: snapshot.plan.source.id,
    liveStreamId: snapshot.plan.source.liveStreamId,
    playSessionId: snapshot.plan.playSessionId,
    positionTicks: snapshot.position.inTicks,
    failed: hasFailed,
  );

  /// Start and progress reports carry the same facts.
  PlaybackProgressInfo _mapProgress(PlaybackSnapshot snapshot) {
    final queue = _queue.state.value;
    final isNewQueue = queue.entries != _sentEntries;
    _sentEntries = queue.entries;
    return PlaybackProgressInfo.of(
      itemId: snapshot.itemId,
      playlistItemId: snapshot.entryId,
      mediaSourceId: snapshot.plan.source.id,
      liveStreamId: snapshot.plan.source.liveStreamId,
      playSessionId: snapshot.plan.playSessionId,
      playMethod: snapshot.plan.method,
      positionTicks: snapshot.position.inTicks,
      audioStreamIndex: snapshot.audioIndex,
      // The server remembers this for the next episode, but only when it is told.
      subtitleStreamIndex: snapshot.subtitleIndex ?? noSubtitles,
      isPaused: snapshot.isPaused,
      canSeek: snapshot.canSeek,
      volumeLevel: snapshot.volume.level,
      isMuted: snapshot.volume.isMuted,
      repeatMode: queue.repeat,
      playbackOrder: queue.order,
      nowPlayingQueue: isNewQueue
          ? [for (final entry in queue.entries) QueueItem.of(id: entry.item.id, playlistItemId: entry.id)]
          : null,
    );
  }

  Future<void> _enqueue(Future<void> Function() report) => _last = _last
      .then((_) => report())
      .onError<Exception>((error, stack) => _logger.error('Playback report failed', error, stack));
}

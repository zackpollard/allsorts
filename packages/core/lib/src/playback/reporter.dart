import 'package:jellyfin_api/jellyfin_api.dart';

import '../library/item_facts.dart';
import '../ports.dart';
import 'planner.dart';

class PlaybackSnapshot {
  const PlaybackSnapshot({
    required this.itemId,
    required this.plan,
    required this.position,
    required this.isPaused,
    required this.audioIndex,
    required this.subtitleIndex,
  });

  final String itemId;
  final PlaybackPlan plan;
  final Duration position;
  final bool isPaused;
  final int? audioIndex;
  final int? subtitleIndex;
}

/// Tells the server what is playing. Reports go out in order, and a failed one
/// never disturbs playback. `stop` also ends the server's conversion.
class PlaybackReporter {
  PlaybackReporter({required JellyfinClient client, required Logger logger, void Function()? onStopped})
    : _client = client,
      _logger = logger,
      _onStopped = onStopped;

  final JellyfinClient _client;
  final Logger _logger;
  final void Function()? _onStopped;
  Future<void> _last = Future.value();

  Future<void> start(PlaybackSnapshot snapshot) =>
      _enqueue(() => _client.session.reportPlaybackStart(body: PlaybackStartInfo(_mapProgress(snapshot).json)));

  Future<void> progress(PlaybackSnapshot snapshot) =>
      _enqueue(() => _client.session.reportPlaybackProgress(body: _mapProgress(snapshot)));

  Future<void> stop(PlaybackSnapshot snapshot) => _enqueue(() async {
    await _client.session.reportPlaybackStopped(
      body: PlaybackStopInfo.of(
        itemId: snapshot.itemId,
        mediaSourceId: snapshot.plan.sourceId,
        playSessionId: snapshot.plan.playSessionId,
        positionTicks: snapshot.position.inTicks,
      ),
    );
    _onStopped?.call();
  });

  /// Ends the conversion of a video that never started. Marked as failed, so the
  /// server leaves the watch history alone.
  Future<void> abandon(PlaybackSnapshot snapshot) => _enqueue(
    () => _client.session.reportPlaybackStopped(
      body: PlaybackStopInfo.of(
        itemId: snapshot.itemId,
        mediaSourceId: snapshot.plan.sourceId,
        playSessionId: snapshot.plan.playSessionId,
        positionTicks: snapshot.position.inTicks,
        failed: true,
      ),
    ),
  );

  /// Start and progress reports carry the same facts.
  PlaybackProgressInfo _mapProgress(PlaybackSnapshot snapshot) => PlaybackProgressInfo.of(
    itemId: snapshot.itemId,
    mediaSourceId: snapshot.plan.sourceId,
    playSessionId: snapshot.plan.playSessionId,
    playMethod: snapshot.plan.method,
    positionTicks: snapshot.position.inTicks,
    audioStreamIndex: snapshot.audioIndex,
    subtitleStreamIndex: snapshot.subtitleIndex,
    isPaused: snapshot.isPaused,
    canSeek: true,
  );

  Future<void> _enqueue(Future<void> Function() report) => _last = _last
      .then((_) => report())
      .onError<Exception>((error, stack) => _logger.error('Playback report failed', error, stack));
}

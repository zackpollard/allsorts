import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/item_facts.dart';
import '../observable.dart';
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
    this.marks,
    this.entryId,
    this.canSeek = true,
    this.isLeftEarly = false,
    this.volume = const PlaybackVolume(),
  });

  /// Of a stream that nobody watched.
  const PlaybackSnapshot.unused({required this.itemId, required this.plan})
    : marks = null,
      entryId = null,
      position = Duration.zero,
      isPaused = false,
      audioIndex = null,
      subtitleIndex = null,
      canSeek = false,
      isLeftEarly = false,
      volume = const PlaybackVolume();

  final String itemId;

  /// What the server had noted of it before it was played. Null when that cannot be put back.
  final UserItemDataDto? marks;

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
///
/// While [isUnnoted], the server hears only what it takes to go on, and to have back what it opened.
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

  /// Whether nobody is to know what is played.
  final isUnnoted = Observable(false);

  /// Whether the server shows what plays now.
  bool _isTold = false;

  /// The last it noted of the title that is on, also while the stream of that is closed for a while.
  PlaybackSnapshot? _noted;

  /// The queue can be long, so it is sent only when it has changed.
  List<QueueEntry>? _sentEntries;
  Future<void> _last = Future.value();

  /// Completes when nothing is left to tell the server, also when it did not listen.
  Future<void> get isDone => _last;

  Future<void> start(PlaybackSnapshot snapshot) => _tell(snapshot);

  Future<void> progress(PlaybackSnapshot snapshot) => _tell(snapshot);

  Future<void> _tell(PlaybackSnapshot snapshot) => _enqueue(
    noted: () async {
      _noted = snapshot;
      final facts = _mapProgress(snapshot);
      if (_isTold) {
        return _client.session.reportPlaybackProgress(body: facts);
      }

      _isTold = true;
      await _client.session.reportPlaybackStart(body: PlaybackStartInfo(facts.json));
    },
    unnoted: () async {
      await _withdraw();
      await _keepGoing(snapshot.plan);
    },
  );

  Future<void> stop(PlaybackSnapshot snapshot) => _enqueue(
    noted: () async {
      _isTold = false;
      await _client.session.reportPlaybackStopped(body: _mapStop(snapshot));
      if (snapshot.isLeftEarly) {
        await _undoPlayed(snapshot.itemId);
      }
      _onStopped?.call();
    },
    unnoted: () async {
      try {
        await _withdraw();
      } finally {
        await _giveBack(snapshot.plan);
      }
    },
  );

  /// For when nobody is to know any more what is on, and nothing is open that is reported anyway.
  Future<void> withdraw() => _enqueue(noted: () async {}, unnoted: _withdraw);

  /// The title is over. What was noted of it until now stays.
  Future<void> end() => _enqueue(
    noted: () async => _noted = null,
    unnoted: () async {
      try {
        await _withdraw();
      } finally {
        _noted = null;
      }
    },
  );

  /// The server takes any video without a length for watched as soon as it stops.
  Future<void> _undoPlayed(String itemId) async {
    final item = await _client.library.getItem(itemId: itemId);
    if (item.isPlayed) {
      await _client.userData.markUnplayedItem(itemId: itemId);
    }
  }

  /// Ends the conversion of a video that never started. Marked as failed, so the
  /// server leaves the watch history alone.
  Future<void> abandon(PlaybackSnapshot snapshot) => _enqueue(
    noted: () => _client.session.reportPlaybackStopped(body: _mapStop(snapshot, hasFailed: true)),
    unnoted: () => _giveBack(snapshot.plan),
  );

  /// Leaves the server as if this had never been played. Without the numbers of the stream it goes on handing it out.
  Future<void> _withdraw() async {
    final noted = _noted;
    if (noted == null) {
      return;
    }

    if (_isTold) {
      await _client.session.reportPlaybackStopped(body: PlaybackStopInfo.of(itemId: noted.itemId, failed: true));
      _isTold = false;
    }
    if (noted.marks case final UserItemDataDto marks) {
      await _putBack(noted.itemId, marks);
    }
    _noted = null;
    _onStopped?.call();
  }

  Future<void> _putBack(String itemId, UserItemDataDto marks) async {
    if (marks.lastPlayedDate == null) {
      // Nothing else makes the server forget the day.
      await _client.userData.markUnplayedItem(itemId: itemId);
    }
    await _client.userData.updateItemUserData(
      itemId: itemId,
      body: UpdateUserItemDataDto.of(
        playbackPositionTicks: marks.playbackPositionTicks ?? 0,
        playCount: marks.playCount ?? 0,
        played: marks.played ?? false,
        lastPlayedDate: marks.lastPlayedDate,
      ),
    );
  }

  /// The server ends a conversion that it has heard nothing of for a minute, as it does while a video is paused.
  Future<void> _keepGoing(PlaybackPlan plan) async {
    if (plan.method != PlayMethod.directPlay) {
      await _client.session.pingPlaybackSession(playSessionId: plan.playSessionId);
    }
  }

  /// Names no title, because the server writes down whose end it hears of.
  Future<void> _giveBack(PlaybackPlan plan) async {
    final PlaybackPlan(:method, :playSessionId, :source) = plan;
    if (method != PlayMethod.directPlay || source.liveStreamId != null) {
      await _client.session.reportPlaybackStopped(
        body: PlaybackStopInfo.of(playSessionId: playSessionId, liveStreamId: source.liveStreamId, failed: true),
      );
    }
  }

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

  /// What holds is what someone wanted when it happened, even when the server hears of it later.
  Future<void> _enqueue({required Future<void> Function() noted, required Future<void> Function() unnoted}) {
    final report = isUnnoted.value ? unnoted : noted;
    return _last = _last
        .then((_) => report())
        .onError<Exception>((error, stack) => _logger.error('Playback report failed', error, stack));
  }
}

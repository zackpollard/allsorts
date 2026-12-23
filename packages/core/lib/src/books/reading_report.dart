import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../ports.dart';

/// Tells the server where someone is in a book, while they read it.
class ReadingReport {
  ReadingReport({
    required JellyfinClient client,
    required Logger logger,
    required BaseItemDto item,
    required bool Function() isPlayerBusy,
    required bool Function() isFinished,
    required DateTime Function() now,
    bool isUnnoted = false,
    void Function()? onNoted,
    void Function()? onClosed,
  }) : _client = client,
       _logger = logger,
       _item = item,
       _isPlayerBusy = isPlayerBusy,
       _isFinished = isFinished,
       _isUnnoted = isUnnoted,
       _onNoted = onNoted,
       _onClosed = onClosed,
       _now = now;

  final JellyfinClient _client;
  final Logger _logger;
  final BaseItemDto _item;
  final bool Function() _isPlayerBusy;

  /// Whether someone has read up to the end.
  final bool Function() _isFinished;

  /// Called when the server has something new about the book in the end.
  final void Function()? _onNoted;
  final void Function()? _onClosed;

  /// Whether the server is to hear nothing at all of this book.
  final bool _isUnnoted;
  final DateTime Function() _now;

  int? _position;
  bool _isStarted = false;
  bool _hasNews = false;
  DateTime? _savedAt;
  Future<void>? _sending;
  Future<void>? _closing;

  /// Pages are turned faster than the server answers, so only the newest place is sent.
  void moveTo(int ticks) {
    if (ticks == _position || _isUnnoted || _closing != null) {
      return;
    }

    _position = ticks;
    _hasNews = true;
    _sending ??= _send().whenComplete(() => _sending = null);
  }

  /// Marks the book as read when it is finished, which also takes it off the list of books to go on with. The server
  /// never does that by itself. Closing it again only waits for the first time.
  Future<void> close() => _closing ??= _close(isFinished: _isFinished());

  Future<void> _close({required bool isFinished}) async {
    await _sending;
    if (_position case final int ticks) {
      await _try(() => _isStarted && !_isQuiet ? _reportStop(ticks) : _save(ticks));
      if (isFinished) {
        await _try(() => _client.userData.markPlayedItem(itemId: _item.id!));
      }
      _onNoted?.call();
    }
    _onClosed?.call();
  }

  /// The server shows one thing at a time per device, so a book stays quiet while music plays. It must also
  /// stay quiet when the server does not know its length, because any report would then mark it as read.
  bool get _isQuiet => _isPlayerBusy() || (_item.runTimeTicks ?? 0) == 0;

  Future<void> _send() async {
    // Lets the first pages come up before anything is sent.
    await null;
    while (_hasNews) {
      _hasNews = false;
      await _try(() => _isQuiet ? _saveWhenDue(_position!) : _reportMove(_position!));
    }
  }

  Future<void> _reportMove(int ticks) async {
    // A book does not move by itself. Without the pause the server would count on, second by second.
    final facts = PlaybackProgressInfo.of(
      itemId: _item.id,
      mediaSourceId: _item.id,
      positionTicks: ticks,
      isPaused: true,
      canSeek: true,
      playMethod: PlayMethod.directPlay,
    );
    if (!_isStarted) {
      await _client.session.reportPlaybackStart(body: PlaybackStartInfo(facts.json));
      _isStarted = true;
    }
    await _client.session.reportPlaybackProgress(body: facts);
  }

  Future<void> _reportStop(int ticks) => _client.session.reportPlaybackStopped(
    body: PlaybackStopInfo.of(itemId: _item.id, mediaSourceId: _item.id, positionTicks: ticks),
  );

  /// Every save makes other apps load their lists again, so not at every page.
  Future<void> _saveWhenDue(int ticks) async {
    if (_savedAt case final DateTime last when _now().difference(last) < quietSaveInterval) {
      return;
    }

    _savedAt = _now();
    await _save(ticks);
  }

  Future<void> _save(int ticks) => _client.userData.updateItemUserData(
    itemId: _item.id!,
    body: UpdateUserItemDataDto.of(playbackPositionTicks: ticks, lastPlayedDate: _now()),
  );

  Future<void> _try(Future<void> Function() send) async {
    try {
      await send();
    } on Exception catch (error, stack) {
      _logger.error('Could not save the place in the book', error, stack);
    }
  }
}

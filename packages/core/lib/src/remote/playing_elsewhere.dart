import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../observable.dart';
import '../ports.dart';
import '../realtime/server_events.dart';
import 'remote_player.dart';
import 'session_news.dart';

/// A device of this person that plays something without having been chosen here, such as the TV that they have on while
/// they hold their phone. Nothing from here plays there because of that.
///
/// The server tells about it by itself. It is asked only when somebody begins to watch, and when the line to it is a new
/// one.
class PlayingElsewhere {
  PlayingElsewhere({
    required JellyfinClient client,
    required ServerEvents events,
    required SessionNews news,
    required String userId,
    required RemotePlayer Function(SessionInfoDto device) control,
    required bool Function() isChosen,
    required Logger logger,
  }) : _client = client,
       _events = events,
       _news = news,
       _userId = userId,
       _control = control,
       _isChosen = isChosen,
       _logger = logger;

  final JellyfinClient _client;
  final ServerEvents _events;
  final SessionNews _news;
  final String _userId;
  final RemotePlayer Function(SessionInfoDto device) _control;

  /// Whether a device is chosen, which then is the only one that matters.
  final bool Function() _isChosen;
  final Logger _logger;

  /// It stays the same one for as long as it plays, also while others do. Null while there is none, or nobody watches.
  final remote = Observable<RemotePlayer?>(null);

  void Function()? _stopFollowing;
  List<void Function()> _stops = const [];
  int _watchers = 0;
  int _keepers = 0;

  /// Whether somebody controls it. It then stays when nothing plays there any more, because they may be on their way to
  /// something else.
  bool get isKept => _keepers > 0;

  /// Looks out for one until what this returns is called.
  void Function() watch() {
    if (++_watchers == 1) {
      _stops = [
        _news.listen(_take),
        _events.isConnected.listen((isConnected) => isConnected ? unawaited(look()) : null),
      ];
      unawaited(look());
    }
    return _once(() {
      if (--_watchers == 0) {
        for (final stop in _stops) {
          stop();
        }
        _stops = const [];
        _dropUnused();
      }
    });
  }

  /// See [isKept]. Until what this returns is called.
  void Function() keep() {
    _keepers++;
    return _once(() {
      _keepers--;
      _dropUnused();
    });
  }

  static void Function() _once(void Function() end) {
    var isOver = false;
    return () {
      if (!isOver) {
        isOver = true;
        end();
      }
    };
  }

  /// Asks the server once. From then on it tells what changes.
  Future<void> look() async {
    if (!_isLooking || !_events.isConnected.value) {
      return;
    }

    try {
      _take(await _client.session.getSessions(controllableByUserId: _userId));
    } on Exception catch (error) {
      _logger.debug('Could not ask what plays elsewhere: $error');
    }
  }

  /// One that is there already, or was chosen, is all that anybody wants.
  bool get _isLooking => _watchers > 0 && remote.value == null && !_isChosen();

  void _take(List<SessionInfoDto> sessions) {
    if (!_isLooking) {
      return;
    }

    final playing = [
      for (final session in sessions)
        if (session.userId == _userId &&
            session.deviceId != _client.identity.deviceId &&
            (session.supportsRemoteControl ?? false) &&
            session.nowPlayingItem != null)
          session,
    ]..sort(_byLikelihood);
    if (playing.firstOrNull case final SessionInfoDto device) {
      final found = _control(device);
      _stopFollowing = found.session.listen((_) => _dropUnused());
      remote.value = found;
      found.follow();
    }
  }

  /// What moves comes first, then what was used last.
  static int _byLikelihood(SessionInfoDto a, SessionInfoDto b) {
    int rank(SessionInfoDto session) => (session.playState?.isPaused ?? false) ? 1 : 0;
    final byMoving = rank(a).compareTo(rank(b));
    final never = DateTime.utc(0);
    return byMoving == 0 ? (b.lastActivityDate ?? never).compareTo(a.lastActivityDate ?? never) : byMoving;
  }

  void _dropUnused() {
    final isUsed = isKept || _watchers > 0 && remote.value?.item != null;
    if (!isUsed) {
      drop();
    }
  }

  /// Gives up on it. What plays there goes on.
  void drop() {
    _stopFollowing?.call();
    _stopFollowing = null;
    remote.value?.close();
    remote.value = null;
  }
}

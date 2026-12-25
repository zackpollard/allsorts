import 'package:jellyfin_api/jellyfin_api.dart';

import '../realtime/server_events.dart';

/// What the server tells about the apps that are signed in, without being asked again. The line to it takes one such wish
/// at a time, so everybody here who wants to hear shares it.
class SessionNews {
  SessionNews({required ServerEvents events}) : _events = events;

  /// The server sends at once what is new, but not more than once a second.
  static const _messageTimes = '0,1000';

  final ServerEvents _events;
  final _listeners = <void Function(List<SessionInfoDto> sessions)>{};
  List<void Function()> _stops = const [];

  /// Returns what ends it.
  void Function() listen(void Function(List<SessionInfoDto> sessions) onTold) {
    _listeners.add(onTold);
    if (_listeners.length == 1) {
      final news = _events.on(SessionMessageType.sessions).listen(_onEvent);
      _stops = [
        () => news.cancel().ignore(),
        // A new line knows nothing of what was wished for on the one before.
        _events.isConnected.listen((isConnected) => isConnected ? _begin() : null),
      ];
      _begin();
    }
    return () => _leave(onTold);
  }

  void _begin() => _events.send(SessionMessageType.sessionsStart, _messageTimes);

  void _leave(void Function(List<SessionInfoDto> sessions) onTold) {
    if (!_listeners.remove(onTold) || _listeners.isNotEmpty) {
      return;
    }

    for (final stop in _stops) {
      stop();
    }
    _stops = const [];
    _events.send(SessionMessageType.sessionsStop);
  }

  void _onEvent(ServerEvent event) {
    if (event.data case final List<Object?> data) {
      final sessions = [for (final session in data.whereType<Map<String, Object?>>()) SessionInfoDto(session)];
      for (final onTold in [..._listeners]) {
        onTold(sessions);
      }
    }
  }
}

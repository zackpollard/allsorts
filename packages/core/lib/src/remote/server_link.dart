import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/item_facts.dart';
import '../playback/playback.dart';
import '../ports.dart';
import '../realtime/server_events.dart';
import 'remote_link.dart';

/// To an app that is signed in to the server, which passes everything on.
class ServerLink implements RemoteLink {
  ServerLink({
    required JellyfinClient client,
    required ServerEvents events,
    required String userId,
    required SessionInfoDto session,
    required Duration Function() steady,
    required Logger logger,
  }) : _client = client,
       _events = events,
       _userId = userId,
       _session = session,
       _steady = steady,
       _logger = logger;

  /// The server sends at once what is new, but not more than once a second.
  static const _messageTimes = '0,1000';

  final JellyfinClient _client;
  final ServerEvents _events;
  final String _userId;
  final Duration Function() _steady;
  final Logger _logger;

  /// The app, as the server described it last.
  SessionInfoDto _session;
  late final void Function(SessionInfoDto session) _onTold;
  late final void Function(RemotePlayerProblem problem) _onProblem;
  List<void Function()> _stops = const [];

  /// Whether the server tells about the app by itself, which it does only for one's own.
  bool _isTold = false;
  bool _isLooking = false;
  Duration? _missingSince;

  bool get _isOpen => _stops.isNotEmpty;

  @override
  void follow({
    required void Function(SessionInfoDto session) onTold,
    required void Function(RemotePlayerProblem problem) onProblem,
  }) {
    _onTold = onTold;
    _onProblem = onProblem;
    final sessions = _events.on(SessionMessageType.sessions).listen(_onSessions);
    final looks = Timer.periodic(remoteLookInterval, (_) => _isTold ? null : unawaited(_look()));
    _stops = [
      () => unawaited(sessions.cancel()),
      looks.cancel,
      _events.isConnected.listen((isConnected) {
        _isTold = false;
        isConnected ? _listen() : null;
      }),
    ];
    _listen();
  }

  @override
  void close() {
    if (!_isOpen) {
      return;
    }

    for (final stop in _stops) {
      stop();
    }
    _stops = const [];
    _events.send(SessionMessageType.sessionsStop);
  }

  void _listen() => _events.send(SessionMessageType.sessionsStart, _messageTimes);

  void _onSessions(ServerEvent event) {
    final data = event.data;
    if (data is List<Object?>) {
      _isTold = _receive([for (final session in data.whereType<Map<String, Object?>>()) SessionInfoDto(session)]);
    }
  }

  bool _receive(List<SessionInfoDto> sessions) {
    final found = _findIn(sessions);
    if (found == null) {
      return false;
    }

    _missingSince = null;
    _onTold(_session = found);
    return true;
  }

  /// The app in a list of all of them. It gets another ID when it starts anew.
  SessionInfoDto? _findIn(List<SessionInfoDto> sessions) {
    bool isSame(SessionInfoDto other) =>
        other.deviceId == _session.deviceId && other.client == _session.client && other.userId == _session.userId;
    final reachable = sessions.where((other) => other.supportsRemoteControl ?? false);
    return reachable.where((other) => other.id == _session.id).firstOrNull ?? reachable.where(isSame).firstOrNull;
  }

  /// Asks after an app that the server does not tell about.
  Future<void> _look() async {
    if (_isLooking) {
      return;
    }

    _isLooking = true;
    try {
      final sessions = await _client.session.getSessions(controllableByUserId: _userId);
      if (!_isOpen || _receive(sessions)) {
        return;
      }

      final since = _missingSince ??= _steady();
      if (_steady() - since >= remoteAbsenceLimit) {
        _onProblem(RemotePlayerProblem.gone);
      }
    } on Exception catch (error) {
      _logger.debug('Could not ask after the other device: $error');
    } finally {
      _isLooking = false;
    }
  }

  @override
  Future<void> play(
    List<BaseItemDto> items, {
    required int start,
    required Duration from,
    required TrackChoice tracks,
  }) => _ask(
    (api, id) => api.play(
      sessionId: id,
      playCommand: PlayCommand.playNow,
      itemIds: [for (final item in items) item.id!],
      startIndex: start,
      startPositionTicks: from.inTicks,
      mediaSourceId: tracks.sourceId,
      audioStreamIndex: tracks.audioIndex,
      subtitleStreamIndex: tracks.subtitleIndex,
    ),
  );

  @override
  Future<void> add(List<BaseItemDto> items, {required bool isNext}) => _ask(
    (api, id) => api.play(
      sessionId: id,
      playCommand: isNext ? PlayCommand.playNext : PlayCommand.playLast,
      itemIds: [for (final item in items) item.id!],
    ),
  );

  @override
  Future<void> control(PlaystateCommand command) =>
      _ask((api, id) => api.sendPlaystateCommand(sessionId: id, command: command));

  @override
  Future<void> seekTo(Duration position) => _ask(
    (api, id) =>
        api.sendPlaystateCommand(sessionId: id, command: PlaystateCommand.seek, seekPositionTicks: position.inTicks),
  );

  /// The server takes arguments only as texts.
  @override
  Future<void> obey(GeneralCommandType command, Map<String, Object> arguments) => _ask(
    (api, id) => api.sendFullGeneralCommand(
      sessionId: id,
      body: GeneralCommand.of(
        name: command,
        arguments: {for (final MapEntry(:key, :value) in arguments.entries) key: '$value'},
      ),
    ),
  );

  Future<void> _ask(Future<void> Function(SessionApi api, String id) request) async {
    try {
      await request(_client.session, _session.id!);
    } on Exception catch (error) {
      throw RemoteLinkFailed(switch (error) {
        RequestRejected(statusCode: 404) => RemotePlayerProblem.gone,
        RequestRejected(statusCode: 400 || 401 || 403) => RemotePlayerProblem.notAllowed,
        _ => RemotePlayerProblem.failed,
      }, '$error');
    }
  }
}

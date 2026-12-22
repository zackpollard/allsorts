import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/library.dart';
import '../observable.dart';
import '../playback/playback.dart';
import '../playback/queue_player.dart';
import '../ports.dart';
import '../realtime/server_events.dart';
import '../sync_play/sync_play.dart';
import 'remote_player.dart';

class RemoteDeviceNotice {
  const RemoteDeviceNotice(this.problem, {required this.name});

  final RemotePlayerProblem problem;

  /// Of the device.
  final String name;
}

/// Playing on another device. Once one is chosen, everything someone plays here goes there.
class RemoteDevices {
  RemoteDevices({
    required JellyfinClient client,
    required ServerEvents events,
    required QueuePlayer player,
    required Library library,
    required SyncPlay syncPlay,
    required String userId,
    required Duration Function() steady,
    required Logger logger,
  }) : _client = client,
       _events = events,
       _player = player,
       _library = library,
       _syncPlay = syncPlay,
       _userId = userId,
       _steady = steady,
       _logger = logger;

  /// The server sends at once what is new, but not more than once a second.
  static const _messageTimes = '0,1000';

  final JellyfinClient _client;
  final ServerEvents _events;
  final QueuePlayer _player;
  final Library _library;
  final SyncPlay _syncPlay;
  final String _userId;
  final Duration Function() _steady;
  final Logger _logger;

  /// The device chosen. Null while this one plays.
  final current = Observable<RemotePlayer?>(null);
  final _notices = StreamController<RemoteDeviceNotice>.broadcast(sync: true);
  final _started = StreamController<void>.broadcast(sync: true);
  List<void Function()> _stops = const [];
  Timer? _looks;

  /// Whether the server tells about the device by itself, which it does only for one's own.
  bool _isTold = false;
  bool _isLooking = false;
  Duration? _missingSince;
  int _choices = 0;

  Stream<RemoteDeviceNotice> get notices => _notices.stream;

  /// Something was sent to the device to be played.
  Stream<void> get started => _started.stream;

  void start() {
    final sessions = _events.on(SessionMessageType.sessions).listen(_onSessions);
    // Whoever sends something here wants it to play here. Two devices could pass it back and forth for ever.
    final plays = _events.all.where(_isPlay).listen((_) => release());
    _stops = [
      () => unawaited(sessions.cancel()),
      () => unawaited(plays.cancel()),
      _events.isConnected.listen((isConnected) {
        _isTold = false;
        isConnected && current.value != null ? _listen() : null;
      }),
      _syncPlay.group.listen((group) => group == null ? null : release()),
    ];
  }

  static bool _isPlay(ServerEvent event) =>
      event.type == SessionMessageType.play ||
      (event.type == SessionMessageType.generalCommand &&
          GeneralCommand(event.fields).name == GeneralCommandType.playTrailers);

  void stop() {
    for (final stop in _stops) {
      stop();
    }
    release();
  }

  /// Devices that can play something for this person right now, their own first.
  Future<List<SessionInfoDto>> getDevices() async {
    final sessions = await _client.session.getSessions(controllableByUserId: _userId);
    int rank(SessionInfoDto session) => session.userId == _userId ? 0 : 1;
    return [
      for (final session in sessions)
        if (session.deviceId != _client.identity.deviceId && (session.supportsRemoteControl ?? false)) session,
    ]..sort((a, b) {
      final byOwner = rank(a).compareTo(rank(b));
      return byOwner == 0 ? (a.deviceName ?? '').compareTo(b.deviceName ?? '') : byOwner;
    });
  }

  /// Plays there from now on, starting with what plays here. Returns whether that worked.
  Future<bool> choose(SessionInfoDto device) async {
    final choice = ++_choices;
    await _syncPlay.leave();
    if (choice != _choices) {
      return false;
    }

    _drop();
    late final RemotePlayer remote;
    remote = RemotePlayer(
      client: _client,
      library: _library,
      session: device,
      steady: _steady,
      logger: _logger,
      onStarted: () => remote == current.value ? _started.add(null) : null,
      onProblem: (problem) => _onProblem(remote, problem),
    );
    final isHandedOver = !_player.isIdle;
    if (isHandedOver) {
      if (!await _handOver(remote) || choice != _choices) {
        return false;
      }

      await _player.stop();
      if (choice != _choices) {
        return false;
      }
    }
    _follow(remote);
    if (isHandedOver) {
      _started.add(null);
    }
    return true;
  }

  Future<bool> _handOver(RemotePlayer remote) {
    final queue = _player.queue.state.value;
    final PlaybackState(:source, :audioIndex, :subtitleIndex, :isLive) = _player.playback.state.value;
    return remote.play(
      [for (final entry in queue.entries) entry.item],
      start: queue.index,
      // On a channel that is the time since it was turned on here.
      from: isLive ? Duration.zero : _player.playback.position.value,
      tracks: TrackChoice(
        sourceId: source?.id,
        audioIndex: audioIndex,
        subtitleIndex: source == null ? null : subtitleIndex ?? noSubtitles,
      ),
    );
  }

  void _follow(RemotePlayer remote) {
    current.value = remote;
    _player.director = remote;
    _missingSince = null;
    _isTold = false;
    _listen();
    _looks = Timer.periodic(remoteLookInterval, (_) => _isTold ? null : unawaited(_look()));
  }

  /// Everything plays here again. What plays there goes on.
  void release() {
    _choices++;
    _drop();
  }

  void _drop() {
    final remote = current.value;
    if (remote == null) {
      return;
    }

    _looks?.cancel();
    remote.close();
    _events.send(SessionMessageType.sessionsStop);
    current.value = null;
    if (_player.director == remote) {
      _player.director = null;
    }
  }

  /// Goes on here with what plays there.
  Future<void> takeBack() async {
    final remote = current.value;
    if (remote == null) {
      return;
    }

    final queue = remote.queue.value;
    // A channel is only ever where it is.
    final position = remote.duration == Duration.zero ? Duration.zero : remote.position;
    final tracks = remote.tracks;
    final stopped = queue.items.isEmpty ? null : remote.stop();
    release();
    if (stopped == null) {
      return;
    }

    await stopped;
    await (queue.items.length == 1
        ? _player.play(queue.items.single, from: position, tracks: tracks)
        : _player.playAll(queue.items, start: queue.index, from: position, tracks: tracks));
  }

  void _listen() => _events.send(SessionMessageType.sessionsStart, _messageTimes);

  void _onSessions(ServerEvent event) {
    final data = event.data;
    if (data is List<Object?>) {
      _isTold = _receive([for (final session in data.whereType<Map<String, Object?>>()) SessionInfoDto(session)]);
    }
  }

  bool _receive(List<SessionInfoDto> sessions) {
    final remote = current.value;
    final found = remote?.findIn(sessions);
    if (found == null) {
      return false;
    }

    _missingSince = null;
    remote!.receive(found);
    return true;
  }

  /// Asks after a device that the server does not tell about.
  Future<void> _look() async {
    final remote = current.value;
    if (_isLooking || remote == null) {
      return;
    }

    _isLooking = true;
    try {
      final sessions = await _client.session.getSessions(controllableByUserId: _userId);
      if (remote != current.value || _receive(sessions)) {
        return;
      }

      final since = _missingSince ??= _steady();
      if (_steady() - since >= remoteAbsenceLimit) {
        _lose(remote);
      }
    } on Exception catch (error) {
      _logger.debug('Could not ask after the other device: $error');
    } finally {
      _isLooking = false;
    }
  }

  void _onProblem(RemotePlayer remote, RemotePlayerProblem problem) =>
      problem == RemotePlayerProblem.gone ? _lose(remote) : _tell(remote, problem);

  void _lose(RemotePlayer remote) {
    if (remote == current.value) {
      release();
    }
    _tell(remote, RemotePlayerProblem.gone);
  }

  void _tell(RemotePlayer remote, RemotePlayerProblem problem) =>
      _notices.add(RemoteDeviceNotice(problem, name: remote.name));
}

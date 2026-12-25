import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/library.dart';
import '../music/music.dart';
import '../music/music_facts.dart';
import '../observable.dart';
import '../playback/playback.dart';
import '../playback/queue_player.dart';
import '../ports.dart';
import '../realtime/server_events.dart';
import '../sync_play/sync_play.dart';
import 'cast_news.dart';
import 'casts.dart';
import 'playing_elsewhere.dart';
import 'remote_link.dart';
import 'remote_player.dart';
import 'server_link.dart';
import 'session_news.dart';

class RemoteDeviceNotice {
  const RemoteDeviceNotice(this.problem, {required this.name});

  final RemotePlayerProblem problem;

  /// Of the device.
  final String name;
}

/// What came of choosing a device.
class DeviceChoice {
  const DeviceChoice.made() : isMade = true, news = null;

  const DeviceChoice.missed([this.news]) : isMade = false;

  final bool isMade;

  /// Why not, where a Chromecast is the reason. Null when something else was chosen meanwhile, or the person said no.
  final CastNews? news;
}

/// Playing on another device. Once one is chosen, everything someone plays here goes there.
class RemoteDevices {
  RemoteDevices({
    required JellyfinClient client,
    required ServerEvents events,
    required QueuePlayer player,
    required Library library,
    required Music music,
    required SyncPlay syncPlay,
    required String userId,
    required Duration Function() steady,
    required Logger logger,
    Casts? casts,
  }) : _client = client,
       _events = events,
       _player = player,
       _library = library,
       _music = music,
       _syncPlay = syncPlay,
       _userId = userId,
       _steady = steady,
       _logger = logger,
       _casts = casts;

  final JellyfinClient _client;
  final ServerEvents _events;
  final QueuePlayer _player;
  final Library _library;
  final Music _music;
  final SyncPlay _syncPlay;
  final String _userId;
  final Duration Function() _steady;
  final Logger _logger;

  /// Null where nothing plays on Chromecasts from here.
  final Casts? _casts;
  late final _news = SessionNews(events: _events);

  /// How it goes with a Chromecast that was chosen, from the first moment on, and what went wrong with it. Null when none
  /// is under way or in use.
  late final Observable<CastNews?> casting = _casts?.news ?? Observable(null);

  /// The device chosen. Null while this one plays.
  final current = Observable<RemotePlayer?>(null);

  /// What this person has on somewhere without having chosen that device.
  late final elsewhere = PlayingElsewhere(
    client: _client,
    events: _events,
    news: _news,
    userId: _userId,
    control: (device) => _control(_linkTo(device), device, _onOtherProblem),
    isChosen: () => current.value != null,
    logger: _logger,
  );

  /// The device that can be controlled from here: the one chosen, or else one that plays anyway.
  RemotePlayer? get controlled => current.value ?? elsewhere.remote.value;

  final _isSeen = Observable(true);

  /// Whether nothing here hears of any device for now, see [rest].
  bool _isResting = false;

  final _notices = StreamController<RemoteDeviceNotice>.broadcast(sync: true);
  final _started = StreamController<void>.broadcast(sync: true);
  List<void Function()> _stops = const [];
  int _choices = 0;

  Stream<RemoteDeviceNotice> get notices => _notices.stream;

  /// Something was sent to the device to be played.
  Stream<void> get started => _started.stream;

  void start() {
    // Whoever sends something here wants it to play here. Two devices could pass it back and forth for ever.
    final plays = _events.all.where(_isPlay).listen((_) => release());
    _stops = [
      () => unawaited(plays.cancel()),
      _syncPlay.group.listen((group) => group == null ? null : release()),
      ?_casts?.isOn.listen((isOn) => isOn ? null : _leaveCast()),
    ];
  }

  /// Also one that is on its way.
  void _leaveCast() {
    if (casting.value != null || current.value == null) {
      release();
    }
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
    elsewhere.drop();
  }

  /// Nobody can see the app any longer. What is controlled from here stays so, and does what it does unheard. A Chromecast
  /// is still heard, over a line of its own.
  void hide() => _isSeen.value = false;

  /// Someone sees the app again.
  void show() => _isSeen.value = true;

  /// The program may stand still from now on, so a Chromecast goes on unheard as well. Completes when that has all that was
  /// asked of it.
  Future<void> rest() async {
    hide();
    _isResting = true;
    await _casts?.rest();
  }

  /// From here on the program goes on.
  void wake() {
    _isResting = false;
    _casts?.wake();
  }

  /// Tells of everything that changes with the device chosen, and of another one, until what this returns is called.
  void Function() followCurrent(void Function() onChange) {
    void Function()? stopFollowing;
    void follow(RemotePlayer? remote) {
      stopFollowing?.call();
      stopFollowing = remote?.session.listen((_) => onChange());
    }

    follow(current.value);
    final stop = current.listen((remote) {
      follow(remote);
      onChange();
    });
    return () {
      stop();
      stopFollowing?.call();
    };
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

  /// Plays there from now on, starting with what plays here. That only ends when something else is to begin there
  /// [instead].
  Future<DeviceChoice> choose(SessionInfoDto device, {BaseItemDto? instead}) async {
    final choice = ++_choices;
    await _syncPlay.leave();
    if (choice != _choices) {
      return const DeviceChoice.missed();
    }

    _drop(isChosen: true);
    return _playOn(_control(_linkTo(device), device, _onProblem), choice, isMoving: instead == null);
  }

  ServerLink _linkTo(SessionInfoDto device) => ServerLink(
    client: _client,
    events: _events,
    news: _news,
    userId: _userId,
    session: device,
    isSeen: _isSeen,
    steady: _steady,
    logger: _logger,
  );

  /// The same for a Chromecast that was found at home. It takes some seconds, and [casting] tells about them and about
  /// whatever goes wrong with it, then and later. [mayTrust] asks the person whether to play there although the device
  /// cannot show that it is real.
  Future<DeviceChoice> cast(
    CastNeighbour device, {
    required Future<bool> Function() mayTrust,
    BaseItemDto? instead,
  }) async {
    final casts = _casts!;
    if (casting.value case CastNews(trouble: null, device: final other) when other.id == device.id) {
      return const DeviceChoice.made();
    }

    if (instead == null ? _findObstacle(device) : device.findObstacle(instead) case final CastTrouble trouble) {
      // Nothing changes for that, also not with a device that is in use.
      return DeviceChoice.missed(CastNews(device, trouble: trouble));
    }

    final choice = ++_choices;
    await _syncPlay.leave();
    if (choice != _choices) {
      return const DeviceChoice.missed();
    }

    _drop(isChosen: true);
    final link = await casts.open(device, mayTrust: mayTrust);
    if (choice != _choices) {
      link?.close();
      return const DeviceChoice.missed();
    }

    if (link == null) {
      return DeviceChoice.missed(casting.value);
    }

    return _playOn(_control(link, link.session, _onCastProblem), choice, isMoving: instead == null);
  }

  /// Why what plays here cannot go on there.
  CastTrouble? _findObstacle(CastNeighbour device) {
    final PlaybackState(:item, :isGrowing) = _player.playback.state.value;
    return isGrowing
        ? CastTrouble.live
        : item == null
        ? null
        : device.findObstacle(item);
  }

  /// Goes on with what this person left playing on a Chromecast, for when somebody comes back to the app. Starts nothing
  /// there, and leaves everything as it is when something plays here or elsewhere.
  Future<void> rejoinCast() async {
    bool isFree() => current.value == null && _player.isIdle;
    if (!isFree() || casting.value?.step != null) {
      return;
    }

    final choice = _choices;
    final link = await _casts?.rejoin();
    if (link == null) {
      return;
    }

    if (choice != _choices || !isFree()) {
      link.close();
      return;
    }

    _follow(_control(link, link.session, _onCastProblem));
  }

  RemotePlayer _control(
    RemoteLink link,
    SessionInfoDto session,
    void Function(RemotePlayer remote, RemotePlayerProblem problem) onProblem,
  ) {
    late final RemotePlayer remote;
    return remote = RemotePlayer(
      link: link,
      library: _library,
      session: session,
      steady: _steady,
      logger: _logger,
      onStarted: () => remote == current.value ? _started.add(null) : null,
      onProblem: (problem) => onProblem(remote, problem),
    );
  }

  /// Hands over what plays here if that [isMoving], as long as [choice] is still the last one, and everything from then on.
  Future<DeviceChoice> _playOn(RemotePlayer remote, int choice, {required bool isMoving}) async {
    final isHandedOver = isMoving && !_player.isIdle;
    if (isHandedOver ? !await _handOver(remote, choice) : !await _clear(choice)) {
      remote.close();
      return DeviceChoice.missed(choice == _choices ? casting.value : null);
    }

    _follow(remote);
    if (isHandedOver) {
      _started.add(null);
    }
    return const DeviceChoice.made();
  }

  /// Returns whether what plays here goes on there now, and [choice] is still the last one.
  Future<bool> _handOver(RemotePlayer remote, int choice) async {
    final queue = _player.queue.state.value;
    final PlaybackState(:source, :audioIndex, :subtitleIndex, :isLive) = _player.playback.state.value;
    final isTaken = await remote.play(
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
    if (!isTaken || choice != _choices) {
      return false;
    }

    return _clear(choice);
  }

  /// Ends what plays here. Returns whether [choice] is still the last one.
  Future<bool> _clear(int choice) async {
    if (!_player.isIdle) {
      await _player.stop();
    }
    return choice == _choices;
  }

  void _follow(RemotePlayer remote) {
    current.value = remote;
    _player.director = remote;
    remote.follow();
    elsewhere.drop();
    if (_isResting) {
      unawaited(_casts?.rest());
    }
  }

  /// Everything plays here again. What plays there goes on. When somebody has chosen that, [rejoinCast] leaves it alone.
  void release({bool isChosen = false}) {
    _leave(isChosen: isChosen);
    unawaited(elsewhere.look());
  }

  void _leave({bool isChosen = false}) {
    _choices++;
    _drop(isChosen: isChosen);
  }

  void _drop({bool isChosen = false}) {
    _casts?.leave(isChosen: isChosen);
    final remote = current.value;
    if (remote == null) {
      return;
    }

    remote.close();
    current.value = null;
    if (_player.director == remote) {
      _player.director = null;
    }
  }

  /// What there is to go on with here: what plays there, or what a Chromecast did not manage.
  RemotePlace? get _placeThere =>
      controlled?.item != null || (casting.value?.trouble?.isEnd ?? false) ? controlled?.place : null;

  bool get canTakeBack => _placeThere != null;

  /// Goes on here with what plays there.
  Future<void> takeBack() async {
    final remote = controlled;
    if (remote == null) {
      return;
    }

    final place = _placeThere;
    final stopped = place == null ? null : remote.stop();
    _leave();
    elsewhere.drop();
    if (place == null) {
      return;
    }

    await stopped;
    final (queue: RemoteQueue(:items, :index, :isWhole), :position, :tracks) = place;
    if (items.length > 1) {
      return _player.playAll(items, start: index, from: position, tracks: tracks);
    }

    final started = _player.play(items.single, from: position, tracks: tracks);
    // A group has a queue of its own.
    if (!isWhole && items.single.isSong && _player.director == null) {
      await _goOnWithAlbum();
    }
    await started;
  }

  /// Nobody knows what was to come after the song that has just begun here. It had better not be silence.
  Future<void> _goOnWithAlbum() async {
    final song = _player.queue.state.value.current!;
    try {
      final songs = await _music.getFollowing(song.item);
      if (_player.queue.state.value.entries.contains(song)) {
        _player.queue.add(songs);
      }
    } on Exception catch (error, stack) {
      _logger.error('Could not find out what comes next', error, stack);
    }
  }

  void _onProblem(RemotePlayer remote, RemotePlayerProblem problem) =>
      problem == RemotePlayerProblem.gone ? _lose(remote) : _tell(remote, problem);

  /// Nobody chose that one, so nobody has to hear that it is away, unless they have their thumb on its buttons.
  void _onOtherProblem(RemotePlayer remote, RemotePlayerProblem problem) {
    final isInUse = elsewhere.isKept;
    if (problem == RemotePlayerProblem.gone) {
      elsewhere.drop();
    }
    if (isInUse || problem != RemotePlayerProblem.gone) {
      _tell(remote, problem);
    }
  }

  /// [casting] tells about it.
  void _onCastProblem(RemotePlayer remote, RemotePlayerProblem problem) =>
      problem == RemotePlayerProblem.gone && remote == current.value ? release() : null;

  void _lose(RemotePlayer remote) {
    if (remote == current.value) {
      release();
    }
    _tell(remote, RemotePlayerProblem.gone);
  }

  void _tell(RemotePlayer remote, RemotePlayerProblem problem) =>
      _notices.add(RemoteDeviceNotice(problem, name: remote.name));
}

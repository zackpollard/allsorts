import 'dart:async';

import 'package:cast/cast.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/item_facts.dart';
import '../music/music_facts.dart';
import '../playback/play_queue.dart';
import '../playback/playback.dart';
import '../playback/player.dart';
import '../ports.dart';
import 'cast_news.dart';
import 'cast_page.dart';
import 'cast_server.dart';
import 'cast_stage.dart';
import 'remote_link.dart';

/// A film on its way to the screen or on it, until the next.
class _Film {
  _Film(this.index, {required this.from, required this.tracks, required this.since});

  /// In the queue.
  final int index;
  final Duration from;
  final TrackChoice tracks;

  /// Since when nothing moves, which begins when somebody asks for it. Null while it moves.
  Duration? since;

  /// How often the page was told to play it, and when last.
  int tries = 0;
  Duration? toldAt;

  /// Whether that was done once more for a page that listens.
  bool isInsisted = false;

  /// Since when the page has it on. Null while it has not.
  Duration? takenAt;

  /// Whether less of it was thought of, because nothing came. Before that the server is asked how it gets on. It counts
  /// as done for what somebody finds there who comes back: only what they press ends that.
  bool isWeighed = false;
  bool isLookedInto = false;

  /// Whether it got anywhere.
  bool hasMoved = false;

  /// Where somebody wants it to be, until it has got there or has gone on without that for a while.
  ({Duration place, Duration until})? jump;

  bool get isTaken => takenAt != null;

  /// Whether it comes without us.
  bool get isUnderway => isTaken || toldAt != null;
}

/// What was sent to a device, and what of that was on last. There is nothing else to go by while the page says nothing.
class CastSent {
  const CastSent(this.items, {this.index = 0, this.from = Duration.zero, this.sourceId, this.conversion});

  final List<BaseItemDto> items;
  final int index;
  final Duration from;
  final String? sourceId;

  /// What the server converts for it.
  final String? conversion;
}

/// To Jellyfin's page on a Chromecast, with no server in between.
///
/// The page is told what to play and does the rest with the server itself, so it plays on without us.
class CastLink implements RemoteLink {
  /// [onLeft] hears that the device is let go of, and whether it is done with: nothing plays there that was sent from
  /// here.
  CastLink({
    required this.device,
    required CastStage Function({
      required void Function(CastMessage message) onSaid,
      required void Function(CastChange change) onChanged,
    })
    openStage,
    required CastServer server,
    required void Function(CastStep step) onStep,
    required void Function(CastTrouble trouble) onTrouble,
    required void Function(CastSent sent) onSent,
    required Future<void> Function({required bool isDone}) onLeft,
    required Duration Function() steady,
    required Logger logger,
  }) : _server = server,
       _onStep = onStep,
       _onTrouble = onTrouble,
       _onSent = onSent,
       _onLeft = onLeft,
       _steady = steady,
       _logger = logger {
    stage = openStage(onSaid: _hear, onChanged: _onChanged);
  }

  static final _keys = RegExp('api_?key=', caseSensitive: false);
  static const _commands = [
    GeneralCommandType.setVolume,
    GeneralCommandType.mute,
    GeneralCommandType.unmute,
    GeneralCommandType.setAudioStreamIndex,
    GeneralCommandType.setSubtitleStreamIndex,
  ];

  final CastNeighbour device;
  final CastServer _server;
  final void Function(CastStep step) _onStep;
  final void Function(CastTrouble trouble) _onTrouble;
  final void Function(CastSent sent) _onSent;
  final Future<void> Function({required bool isDone}) _onLeft;
  final Duration Function() _steady;
  final Logger _logger;
  late final CastStage stage;

  /// Set before anything is asked of the page.
  late CastSender sender;

  /// Whether an idle page stays when this lets go of it, as long as nobody has asked for anything: the next title of the
  /// queue may be about to begin.
  bool isPageKept = false;

  /// When the device was chosen, for the first film, as whoever waits for that waits since then.
  Duration? askedAt;

  RemoteListener? _onTold;
  void Function(RemotePlayerProblem problem)? _onProblem;

  /// What the page says. Another one when the page is.
  CastPlaying _playing = CastPlaying();
  Duration? _spokeAt;

  /// When it was last asked what is on, for as long as it says nothing.
  Duration _lookedAt = Duration.zero;

  /// When the page last said where the film is, which it does not do while the line is cut, and since when the film is
  /// there at all.
  Duration _placedAt = Duration.zero;
  Duration _cameAt = Duration.zero;

  /// What ended last, when, and from when on it means something that the server does not list it. Without an ID it was
  /// not ours.
  ({String? itemId, Duration at, Duration listedBy})? _over;

  /// The last one that the page began, by [CastPlaying.session].
  int? _begun;
  final _heard = StreamController<void>.broadcast();

  /// What was sent there. The page goes through it by itself.
  List<BaseItemDto> _items = const [];
  int _index = 0;

  /// What is on, or should be. Null when nothing is, or nothing that was sent from here.
  _Film? _film;

  /// The server did not keep up with what was sent last, so the page gets [castLessBitrate] at most.
  bool _isLess = false;

  /// Titles that the page has yet to begin, each as often as it was told to. It may not have heard all of that.
  final _due = <String>[];

  /// Completes when the page was told to play what somebody wants, or never will be.
  Future<void> _beginning = Future.value();

  /// When something was over there. The page may be about to go on with what only it knows.
  Duration? _overAt;

  /// The last title of ours that the page had on.
  String? _played;
  Future<void> _stopped = Future.value();

  /// Completes when the server was told all that the page could not tell it.
  Future<void> _reported = Future.value();

  /// While the page goes because we want it to. Then it only counts whether its film has come after all.
  Future<void>? _ending;
  Timer? _beat;

  /// When it was last told how the device is, what that was apart from the place, and what tells the place later.
  Duration? _toldAt;
  Object? _told;
  Timer? _later;

  /// The line is cut for now. What is said waits, so nothing is said twice meanwhile.
  bool _isAway = false;

  /// Nobody is here to see what the device does. With [_isAsleep] it was so until just now.
  bool _isResting = false;
  bool _isAsleep = false;

  /// Whether the page is still to hear us on this line. It says how it is only to whoever spoke last.
  bool _isUnheard = false;
  bool _isLost = false;
  Future<void>? _left;

  bool get _isMoving => _playing.phase == CastPhase.playing || _playing.phase == CastPhase.paused;

  /// Whether the player still loads what is on. It does nothing else until the first of that is there, whatever it is
  /// told.
  bool get _isComing => _playing.phase == CastPhase.loading && _playing.place == null;

  /// Whether a song is on its way. That does not take long, so the page is left to it.
  bool get _isSongComing {
    final id = _due.lastOrNull ?? (_isComing ? _playing.itemId : null);
    return id != null && _items.any((item) => item.id == id && item.isSong);
  }

  /// Somebody else has something on.
  bool get _isTheirs => _playing.phase != CastPhase.idle && !_isOurs;

  /// Whether what is on was sent from here. Then our token is in its address, unless that leads past the server.
  bool get _isOurs => switch (_playing.address) {
    final String address when _keys.hasMatch(address) => address.contains(sender.token),
    final String _ => _items.any((item) => item.id == _playing.itemId),
    null => _playing.isSilent && _playing.itemId != null,
  };

  /// What the server calls the device. The address of a film that it converts says that. It is surer than what we make of
  /// the name, because the page keeps the ID that it had first.
  String get _deviceId => _playing.deviceId ?? sender.deviceId;

  // What the device is

  @override
  void follow({required RemoteListener onTold, required void Function(RemotePlayerProblem problem) onProblem}) {
    _onTold = onTold;
    _onProblem = onProblem;
    askedAt = null;
    _sayStep();
    _tellNow();
  }

  void _sayStep() => _onStep(_film?.since == null ? CastStep.ready : CastStep.starting);

  /// The device as an app that is signed in to the server, with what it has on.
  SessionInfoDto get session {
    final film = _film;
    final volume = stage.volume;
    return SessionInfoDto({
      'Id': device.id,
      'DeviceId': device.id,
      'DeviceName': device.name,
      'SupportsRemoteControl': true,
      'SupportedCommands': [for (final command in _commands) command.value],
      if (film != null) ...{
        'NowPlayingItem': _describe(_items[film.index]),
        'NowPlayingQueue': [
          for (final (index, item) in _items.indexed) {'Id': item.id, 'PlaylistItemId': '$index'},
        ],
        'PlaylistItemId': '${film.index}',
      },
      'PlayState': {
        if (volume != null) ...{
          'VolumeLevel': (volume.level * PlaybackVolume.highest).round(),
          'IsMuted': volume.isMuted,
        },
        if (film != null) ..._describePlace(film),
      },
    });
  }

  /// The page knows which tracks there are, and the title only what it had where it was chosen.
  Json _describe(BaseItemDto item) {
    final said = _playing.item;
    return said?.id == item.id ? {...said!.json, ...item.json, 'MediaStreams': ?said.json['MediaStreams']} : item.json;
  }

  Json _describePlace(_Film film) {
    final TrackChoice(:sourceId, :audioIndex, :subtitleIndex) = _tracksOf(film);
    return {
      'PositionTicks': _placeOf(film).inTicks,
      'IsPaused': film.isTaken && _playing.phase == CastPhase.paused,
      'CanSeek': film.isTaken ? _playing.canSeek : _items[film.index].runtime != null,
      'MediaSourceId': ?sourceId,
      'AudioStreamIndex': ?audioIndex,
      'SubtitleStreamIndex': ?subtitleIndex,
    };
  }

  /// Until the page has it on, that is what was asked for.
  TrackChoice _tracksOf(_Film film) => film.isTaken
      ? TrackChoice(sourceId: _playing.sourceId, audioIndex: _playing.audioIndex, subtitleIndex: _playing.subtitleIndex)
      : film.tracks;

  Duration _placeOf(_Film film) => film.jump?.place ?? (film.isTaken ? _place : null) ?? film.from;

  /// Where what is on has got to. Null until it is there.
  Duration? get _place => switch (_playing.place) {
    final Duration place when _playing.phase == CastPhase.playing => place + _steady() - _placedAt,
    final place => place,
  };

  /// The page says several times a second where it is, which nobody needs.
  void _tell() {
    final said = (
      _film,
      _film?.isTaken,
      _playing.phase,
      (_playing.sourceId, _playing.audioIndex, _playing.subtitleIndex, _playing.canSeek),
      _playing.item == null,
      _items,
      (stage.volume?.level, stage.volume?.isMuted),
    );
    final rest = _toldAt == null ? Duration.zero : _toldAt! + castTellInterval - _steady();
    if (said != _told || rest <= Duration.zero) {
      _told = said;
      return _tellNow();
    }

    _later ??= Timer(rest, _tellNow);
  }

  void _tellNow() {
    _later?.cancel();
    _later = null;
    _toldAt = _steady();
    _onTold?.call(session, isHeld: _film != null && !(_film!.isTaken && _isMoving));
  }

  // What the page says

  void _hear(CastMessage message) {
    final CastPlaying(:hasSpoken, :phase, :session, :itemId, :place) = _playing;
    if (!_playing.hear(message)) {
      return;
    }

    final now = _steady();
    _placedAt = _playing.isPlaceNew ? now : _placedAt;
    if (_ending != null) {
      return _heard.add(null);
    }

    if (!hasSpoken) {
      _spokeAt = now;
    }
    if (_playing.phase == CastPhase.idle && phase != CastPhase.idle) {
      _over = (itemId: _isOurs ? _playing.itemId : null, at: now, listedBy: _findListedBy(now));
    }
    if (_playing.isPlaceNew && (place == null || _playing.session != session)) {
      // What nobody knows anything of may have been there already.
      _onCame(hasLoaded: phase == CastPhase.loading && (hasSpoken || itemId != null));
    }
    if (_playing.refusedStop case final CastStop stop) {
      _playing.refusedStop = null;
      _endConversion();
      _isOurs ? _report(stop, deviceId: _deviceId) : null;
    }
    _follow();
    _heard.add(null);
    _tell();
  }

  /// From when on the server lists what has ended [at] for as long as it has not answered the stop of that.
  Duration _findListedBy(Duration at) {
    if (_playing.place != null && _isOurs) {
      return _cameAt + castSettle;
    }

    // It may never hear of a film that did not come, and the end of what it converts for that takes as long.
    return at + (_playing.place == null && _playing.conversion != null ? castStopLimit : castSettle);
  }

  /// The first of what is on is there.
  void _onCame({required bool hasLoaded}) {
    _cameAt = _steady();
    // Somebody else may have chosen one of a title that was there already.
    final isWrong = _playing.texts.any((id) => id != _playing.subtitleIndex);
    hasLoaded && isWrong && _isOurs ? _hideText() : null;
  }

  /// The page looks for the text that was chosen, and finding none it leaves on the last one.
  void _hideText() => stage
      .askPlayer({'type': 'EDIT_TRACKS_INFO', 'mediaSessionId': _playing.session, 'activeTrackIds': const <int>[]})
      .onError<CastException>((error, _) => _logger.debug('Could not switch the text off: $error'))
      .ignore();

  void _report(CastStop stop, {required String deviceId}) =>
      _awaitOnLeaving(_server.reportStop(stop, deviceId: deviceId));

  /// Nobody watches it any more. The server then answers a stop at once, and does not always get one.
  void _endConversion() {
    if (_playing.conversion case final String id) {
      _awaitOnLeaving(_server.endConversion(id));
    }
  }

  void _awaitOnLeaving(Future<void> work) => _reported = _reported.then((_) => work);

  void _follow() {
    if (_playing.refusal case final Json reason) {
      _logger.debug('The page on the Chromecast says no: ${reason['type']} ${reason['message']}');
      final trouble = _playing.isCutOff ? CastTrouble.outOfReach : CastTrouble.gaveUp;
      _playing.refusal = null;
      return _fail(trouble);
    }

    if (_playing.phase == CastPhase.idle) {
      return _onIdle();
    }

    if (_playing.session != _begun && _playing.itemId != null) {
      _begun = _playing.session;
      _onBegun(_playing.itemId!);
    }
    final film = _film;
    if (film == null || !film.isTaken) {
      return;
    }

    if (_isMoving) {
      _isUnheard ? _ask(CastCommand.identify).ignore() : null;
      final place = _playing.place ?? film.from;
      if (film.jump case (
        place: final wanted,
        :final until,
      ) when _steady() >= until || (place - wanted).abs() < remoteSeekTolerance) {
        film.jump = null;
      }
      film
        ..since = null
        ..hasMoved = film.hasMoved || (place - film.from).abs() >= castMoved;
      film.hasMoved ? _due.clear() : null;
      _onStep(CastStep.ready);
    } else {
      film.since ??= _steady();
      _wait();
    }
  }

  /// The page has something new on.
  void _onBegun(String id) {
    final film = _film;
    _due.remove(id);
    _played = _isOurs ? id : _played;
    if (film != null && film.isUnderway && id == _items[film.index].id) {
      film.takenAt = _steady();
      return _keep();
    }

    if (film != null && !film.isTaken) {
      // From before it heard what it should play.
      return;
    }

    _film = _isOurs ? _findNext(id) : null;
    _keep();
  }

  /// Says what was sent and what of it is on, for whoever comes back.
  void _keep() {
    if (_film case final _Film film) {
      _onSent(
        CastSent(
          _items,
          index: film.index,
          from: film.from,
          sourceId: _tracksOf(film).sourceId,
          conversion: film.isTaken ? _playing.conversion : null,
        ),
      );
    }
  }

  /// The page has gone on by itself.
  _Film _findNext(String id) {
    bool isIt(BaseItemDto item) => item.id == id;
    final after = _items.indexWhere(isIt, _index + 1);
    _index = after < 0 ? _items.indexWhere(isIt) : after;
    if (_index < 0) {
      // To what comes after a single episode, which it finds by itself.
      _items = [BaseItemDto.of(id: id)];
      _index = 0;
    }
    final now = _steady();
    return _Film(_index, from: _playing.start, tracks: const TrackChoice(), since: now)
      ..takenAt = now
      ..isWeighed = _onTold == null;
  }

  void _onIdle() {
    final film = _film;
    if (film == null || !film.isTaken || _playing.end == CastEnd.replaced) {
      return;
    }

    final isBroken = _playing.end == CastEnd.failed;
    // What nobody has seen there may have been over before.
    if (!isBroken && (film.hasMoved || _begun == null)) {
      return _onOver(film);
    }

    if (!isBroken && _due.contains(_items[film.index].id)) {
      // Told twice, it begins twice.
      film.takenAt = null;
      return;
    }

    _fail(_playing.place == null ? CastTrouble.gaveUp : CastTrouble.stopped);
  }

  void _onOver(_Film film) {
    final next = film.index + 1;
    // Of two that are the same, the page may have had another one on than we think.
    final isSure = _items.where((item) => item.id == _items[film.index].id).length == 1;
    if (_playing.end == CastEnd.finished && isSure && next < _items.length) {
      return _awaitStep(next);
    }

    _film = null;
    _overAt = _steady();
    _sayStep();
  }

  /// The page goes to the title at [index] by itself, or by a word that does not say which one that is.
  void _awaitStep(int index) {
    final now = _steady();
    _film = _Film(index, from: Duration.zero, tracks: const TrackChoice(), since: now)
      ..tries = 1
      ..toldAt = now;
    _index = index;
    _due.add(_items[index].id!);
    _wait();
  }

  void _fail(CastTrouble trouble) {
    if (_film == null) {
      return;
    }

    _film = null;
    _due.clear();
    _endConversion();
    _onTrouble(trouble);
  }

  // What the device does

  void _onChanged(CastChange change) {
    _isLost |= change == CastChange.lost;
    if (_left != null) {
      return;
    }

    switch (change) {
      case CastChange.volume:
        _tell();
      case CastChange.away || CastChange.resting:
        _isAway = true;
        _isAsleep = change == CastChange.resting;
        _playing.isBehind = true;
        _isAsleep ? null : _onStep(CastStep.connecting);
      case CastChange.back:
        _isAway = _isAsleep = false;
        _sayStep();
        greet().onError<CastException>((error, _) => _logger.debug('Could not look at the page: $error')).ignore();
      case CastChange.cleared:
        _onCleared();
      case CastChange.lost:
        _lose();
    }
  }

  void _onCleared() {
    final hadFilm = _film != null;
    hadFilm ? _endConversion() : null;
    _forgetPage();
    _film = null;
    // With nothing on, the page is only put there again for the next film.
    if (hadFilm) {
      // What was over while nobody looked is no news.
      _onProblem?.call(RemotePlayerProblem.gone);
      _isAsleep ? null : _onTrouble(CastTrouble.gone);
    }
  }

  void _forgetPage() {
    _playing = CastPlaying();
    _begun = _spokeAt = _over = null;
    _due.clear();
  }

  void _lose() {
    _onProblem?.call(RemotePlayerProblem.gone);
    _onTrouble(CastTrouble.gone);
  }

  /// Nobody here sees or hears anything of the device from now on, and the program may stand still. A line would only seem
  /// to be there then, so it is cut until [wake]. What was chosen or stopped before gets there first.
  Future<void> rest() async {
    if (_onTold == null) {
      // Nobody has it yet, so it is still made ready.
      return;
    }

    _isResting = true;
    await _beginning;
    await _stopped.onError((_, _) {}).timeout(castStopLimit, onTimeout: () {});
    if (_isResting && !isLeft) {
      stage.rest();
    }
  }

  void wake() {
    _isResting = false;
    stage.wake();
  }

  /// Asks what is on. Changes nothing there.
  Future<void> look() async {
    _lookedAt = _steady();
    if (stage.hasPage) {
      await stage.askPlayer({'type': 'GET_STATUS'});
    }
  }

  /// From now on the page tells us, and not whoever spoke with it before. It hears that from us once its film moves:
  /// over one that does not, it would lay what it shows with nothing on.
  Future<void> greet() async {
    _isUnheard = true;
    if (_playing.isSilent) {
      return;
    }

    _isComing ? look().ignore() : await _isAnswering();
  }

  /// Asks what is on, and returns whether the page says so. It does not while its player loads a film.
  Future<bool> _isAnswering() => Future.any([look().then((_) => true), Future<bool>.delayed(castSilence, () => false)]);

  /// Puts the page there if it is not. Nothing is told by one that was, so it is asked.
  Future<void> launch() async {
    await _ending;
    await stage.launch();
    if (!_playing.hasSpoken && !_playing.isSilent) {
      stage.isFound ? _playing.assume() : null;
      look().ignore();
    }
  }

  /// Goes on with what was [sent] before, when it is on. Returns whether it is, as far as anybody can tell. Between two
  /// titles nothing is for a moment, so [patience] is how long to wait for the next one.
  Future<bool> join(CastSent sent, {required Duration patience}) async {
    _items = sent.items;
    _index = -1;
    if (!await stage.join()) {
      return false;
    }

    _playing.assume();
    final title = await _isAnswering()
        ? null
        : await _server.findTitle(_deviceId).timeout(castSilence, onTimeout: () => null);
    if (_playing.isSilent) {
      _assume(sent, title);
      return true;
    }

    await _until(() => _film != null, limit: patience);
    return _film != null;
  }

  /// Something loads there, which is what was on last or what the page has gone on with since. The server may know that by
  /// its [title].
  void _assume(CastSent sent, String? title) {
    final listed = _items.indexWhere((item) => item.id == title, sent.index);
    final isLast = listed < 0 || listed == sent.index;
    final now = _steady();
    _index = isLast ? sent.index : listed;
    final film = _film =
        _Film(_index, from: isLast ? sent.from : Duration.zero, tracks: const TrackChoice(), since: now)
          ..takenAt = now
          ..isWeighed = true;
    _playing.assume(
      itemId: _items[_index].id,
      start: film.from,
      sourceId: isLast ? sent.sourceId : null,
      conversion: isLast ? sent.conversion : null,
    );
    _keep();
    _wait();
  }

  // What is asked of the page

  @override
  Future<void> play(
    List<BaseItemDto> items, {
    required int start,
    required Duration from,
    required TrackChoice tracks,
  }) => _try(() async {
    await _checkFit([items[start]]);
    _isLess = false;
    await _begin(items, start, from: from, tracks: tracks);
  });

  Future<void> _checkFit(List<BaseItemDto> items) async {
    if (items.map(device.findObstacle).nonNulls.firstOrNull case final CastTrouble trouble) {
      await _refuse(trouble, 'This does not go there');
    }
  }

  /// Whoever waits for it does so [since] then, or from now on. A queue that is too long goes there in part.
  Future<void> _begin(
    List<BaseItemDto> items,
    int index, {
    Duration from = Duration.zero,
    TrackChoice tracks = const TrackChoice(),
    Duration? since,
  }) {
    final (part, start) = takeAround(items, index, limit: castQueueLimit);
    // The page ends what is on by itself, and shows that it is ready only when nothing follows.
    final isLeftToPage = _isSongComing && start < part.length - 1;
    final film = _film = _Film(start, from: from, tracks: tracks, since: since ?? askedAt ?? _steady());
    _items = part;
    _index = start;
    askedAt = null;
    since == null ? _onStep(CastStep.starting) : null;
    final work = _send(film, isLeftToPage: isLeftToPage);
    _beginning = work.onError((_, _) {});
    return work;
  }

  Future<void> _send(_Film film, {required bool isLeftToPage}) async {
    _tell();
    try {
      await _awaitPage();
      if (!isLeftToPage) {
        await _end();
        await _settle();
        // It may have had to go for that.
        await _awaitPage();
      }
      // Something else may have been asked for meanwhile.
      if (_film == film) {
        _keep();
        await _tellToPlay(film);
        _wait();
      }
    } on CastException catch (error) {
      if (_film == film) {
        _film = null;
        _tell();
        error is CastRefused && !stage.hasPage ? await _refuse(CastTrouble.refused, '$error') : null;
        rethrow;
      }
    }
  }

  Future<void> _awaitPage() async {
    await launch();
    final limit = _playing.isSilent ? _lookedAt + castSilence - _steady() : castAgainInterval;
    await _until(() => _playing.hasSpoken, limit: limit);
  }

  /// With nothing left to play the page shows that it is ready as soon as the server has answered its stop. It does not
  /// look whether the next film is on by then, and would cover that.
  Future<void> _settle() async {
    if (_over case (:final itemId, :final at, :final listedBy)) {
      await _pause(listedBy - _steady());
      final until = at + castStopLimit;
      if (itemId != null && !await _awaitReport(itemId, until: until)) {
        await _pause(until - _steady());
      }
    }
  }

  Future<void> _pause(Duration time) async => time > Duration.zero ? await Future<void>.delayed(time) : null;

  /// Ends what is on, or on its way.
  Future<void> _end() async {
    if (_due.isNotEmpty || _isComing) {
      return _endPage();
    }

    if (_playing.phase == CastPhase.idle) {
      return;
    }

    _endConversion();
    // It would come back with the next film, and nobody may be connected by then.
    _isOurs && _playing.texts.isNotEmpty ? _hideText() : null;
    // What someone else has on is none of the page's business with our token.
    _isOurs
        ? await _ask(CastCommand.stop)
        : stage.askPlayer({'type': 'STOP', 'mediaSessionId': _playing.session}).ignore();
    await _until(() => _playing.phase == CastPhase.idle, limit: castStopLimit);
    if (_playing.phase != CastPhase.idle) {
      await _endPage();
    }
  }

  /// Ends the page together with what it has on. A film that has not come yet ends in no other way, and one that is
  /// stopped before that loses the place where somebody was in it.
  Future<void> _endPage() => _ending ??= _clearStage().whenComplete(() => _ending = null);

  Future<void> _clearStage() async {
    final isOurs = _isOurs;
    if (_isUnnamed) {
      await _askForName();
    }
    if (stage.hasPage) {
      await stage.end();
    }
    final deviceId = _deviceId;
    final CastPlaying(:itemId, :start, :sourceId, :isStopTold) = _playing;
    final place = _place ?? start;
    _endConversion();
    _forgetPage();
    _heard.add(null);
    if (isOurs && !isStopTold && itemId != null) {
      // Of a film that still loads the server may have heard that it is at zero, and it keeps that.
      _report(
        CastStop(itemId: itemId, place: place, sourceId: sourceId),
        deviceId: deviceId,
      );
    }
  }

  /// Whether the server may convert something for a film of ours that loads, and we have not heard its name for that. The
  /// server hears that such a film is at zero when the page tells it, so one with a place to lose does not count.
  bool get _isUnnamed => _playing.isSilent && _isOurs && _playing.conversion == null && _playing.start == Duration.zero;

  Future<void> _askForName() async {
    await _ask(CastCommand.repeat, const {'RepeatMode': 'RepeatNone'});
    await _until(() => _playing.hasSpoken && _playing.itemId != null, limit: castSilence);
  }

  Future<void> _tellToPlay(_Film film) {
    final TrackChoice(:sourceId, :audioIndex, :subtitleIndex) = film.tracks;
    final item = _items[film.index];
    film
      ..tries += 1
      ..toldAt = _steady();
    _due.add(item.id!);
    return _ask(CastCommand.play, {
      'items': [for (final item in _items) shortenForCast(item)],
      'startIndex': film.index,
      'startPositionTicks': film.from.inTicks,
      // The server does not listen to the tracks without it.
      if ((sourceId ?? audioIndex ?? subtitleIndex) != null)
        'mediaSourceId': sourceId ?? item.mediaSources.firstOrNull?.id ?? item.id,
      'audioStreamIndex': ?audioIndex,
      'subtitleStreamIndex': ?subtitleIndex,
    });
  }

  /// Looks after the film until it moves.
  void _wait() => _left == null ? _beat ??= Timer.periodic(castBeat, (_) => _onBeat()) : null;

  void _onBeat() {
    final film = _film;
    final since = film?.since;
    if (film == null || since == null) {
      _beat?.cancel();
      _beat = null;
      return;
    }

    if (_isAway) {
      return;
    }

    final now = _steady();
    if (_playing.isSilent && now - since >= castSilenceLimit) {
      return _lose();
    }

    if (_playing.isSilent && now - _lookedAt >= answerLimit) {
      look().ignore();
    }
    if (film.takenAt case final Duration takenAt) {
      // One that has moved waits for the network, and goes on by itself.
      if (!film.isWeighed && !film.hasMoved) {
        _weigh(film, waited: now - (takenAt > since ? takenAt : since));
      }
      return now - since < castPatience ? null : _onStep(CastStep.waiting);
    }

    final toldAt = film.toldAt;
    if (toldAt == null) {
      return;
    }

    final spokeAt = _spokeAt;
    if (spokeAt == null) {
      final isOver = film.tries == castTries;
      return now - toldAt < castAgainInterval
          ? null
          : isOver
          ? _giveUp(CastTrouble.gaveUp)
          : _tellAgain(film);
    }

    final isHeard = toldAt >= spokeAt;
    final waited = now - (isHeard ? toldAt : spokeAt);
    if (now - since >= castPatience && waited >= castTakeLimit) {
      // It asks the server for the title first, and says nothing when no answer comes.
      _giveUp(CastTrouble.outOfReach);
    } else if (isHeard ? !film.isInsisted && waited >= castInsistDelay : waited >= castAgainInterval) {
      film.isInsisted = isHeard;
      _tellAgain(film);
    }
  }

  void _weigh(_Film film, {required Duration waited}) {
    if (waited >= castLessDelay) {
      _try(() => _tryLess(film)).ignore();
    } else if (waited >= castStruggleDelay && !film.isLookedInto) {
      film.isLookedInto = true;
      _try(() => _lookInto(film)).ignore();
    }
  }

  Future<void> _lookInto(_Film film) async {
    if (await _server.isStruggling(_deviceId) && !film.isWeighed) {
      await _tryLess(film);
    }
  }

  Future<void> _tryLess(_Film film) async {
    film.isWeighed = true;
    if (_isLess || sender.bitrate <= castLessBitrate) {
      return;
    }

    final tracks = _tracksOf(film);
    final rate = await _server.findRate(_items[film.index].id!, sourceId: tracks.sourceId);
    if (film == _film && film.since != null && rate != null && rate > castLessBitrate) {
      _logger.debug('Nothing comes of $rate bits a second, so the Chromecast gets less');
      _isLess = true;
      await _begin(_items, film.index, from: _placeOf(film), tracks: tracks, since: film.since);
    }
  }

  void _tellAgain(_Film film) => unawaited(
    _tellToPlay(film).onError<CastException>((error, _) => _logger.debug('Could not tell the page again: $error')),
  );

  void _giveUp(CastTrouble trouble) {
    _withdraw();
    _end().onError<CastException>((error, _) => _logger.debug('Could not stop the page: $error')).ignore();
    _tell();
    _onTrouble(trouble);
  }

  @override
  Future<void> control(PlaystateCommand command) => _try(
    () => switch (command) {
      PlaystateCommand.stop => _stop(),
      PlaystateCommand.pause => _ask(CastCommand.pause),
      PlaystateCommand.unpause => _ask(CastCommand.unpause),
      PlaystateCommand.nextTrack => _step(1, CastCommand.next),
      PlaystateCommand.previousTrack => _step(-1, CastCommand.previous),
      _ => _refuse(CastTrouble.impossible, 'The page has no word for ${command.value}'),
    },
  );

  Future<void> _stop() {
    _withdraw();
    isPageKept = false;
    _onStep(CastStep.ready);
    _tell();
    _stopped = _end()..ignore();
    // Whoever wants to go on elsewhere does not wait for a line that is cut.
    return _stopped.timeout(castStopLimit, onTimeout: () {});
  }

  /// Nobody wants to see any more what was on or should have been.
  void _withdraw() {
    _film = _overAt = null;
    stage.callOff();
  }

  /// Shows the wish at once. The page is faster by itself than with everything sent anew. It does not listen while a film
  /// loads, though, and would lay over the last one that it is ready.
  Future<void> _step(int by, CastCommand command) async {
    final film = _film;
    if (film == null) {
      return;
    }

    final index = film.index + by;
    if (index < 0 || index >= _items.length) {
      // The page may know more titles than we do.
      return _ask(command);
    }

    if (!film.isTaken || (!_items[film.index].isSong && (_isComing || index == _items.length - 1))) {
      return _begin(_items, index);
    }

    _awaitStep(index);
    _tell();
    await _ask(command);
  }

  @override
  Future<void> seekTo(Duration position) => _try(() async {
    final film = _film;
    if (film == null) {
      return;
    }

    if (!film.isTaken || (_isComing && !_items[film.index].isSong)) {
      return _begin(_items, film.index, from: position, tracks: _tracksOf(film));
    }

    film.jump = (place: position, until: _steady() + remoteAnswerLimit);
    // The page wants whole seconds.
    await _ask(CastCommand.seek, {'position': position.inSeconds});
  });

  @override
  Future<void> add(List<BaseItemDto> items, {required bool isNext}) => _try(() async {
    await _checkFit(items);
    final film = _film;
    if (film == null) {
      return _begin(items, 0);
    }

    if (isNext && film.index < _items.length - 1) {
      return _refuse(CastTrouble.impossible, 'The page puts everything at the end');
    }

    _items = [..._items, ...items];
    _keep();
    _tell();
    await _ask(CastCommand.addLast, {
      'items': [for (final item in items) shortenForCast(item)],
    });
  });

  @override
  Future<void> obey(GeneralCommandType command, Map<String, Object> arguments) => _try(
    () => switch ((command, arguments)) {
      (GeneralCommandType.setVolume, {'Volume': final int level}) => stage.setVolume(level / PlaybackVolume.highest),
      (GeneralCommandType.mute, _) => stage.setMuted(isMuted: true),
      (GeneralCommandType.unmute, _) => stage.setMuted(isMuted: false),
      (GeneralCommandType.setAudioStreamIndex, {'Index': final int index}) => _choose(audio: index),
      (GeneralCommandType.setSubtitleStreamIndex, {'Index': final int index}) => _choose(subtitle: index),
      _ => _refuse(CastTrouble.impossible, 'The page has no word for ${command.value}'),
    },
  );

  /// The page has words for other tracks, but sends the server numbers with them that it does not take. So everything
  /// begins once more, where it is.
  Future<void> _choose({int? audio, int? subtitle}) {
    final work = _beginWith(audio: audio, subtitle: subtitle);
    _beginning = work.onError((_, _) {});
    return work;
  }

  Future<void> _beginWith({int? audio, int? subtitle}) async {
    final film = _film;
    if (film == null) {
      return;
    }

    if (film.isTaken && !_isComing) {
      // It only tells by itself now and then where it is.
      await stage.askPlayer({'type': 'GET_STATUS'});
    }
    if (_film != film) {
      return;
    }

    final TrackChoice(:sourceId, :audioIndex, :subtitleIndex) = _tracksOf(film);
    await _begin(
      _items,
      film.index,
      from: _placeOf(film),
      tracks: TrackChoice(
        sourceId: sourceId,
        audioIndex: audio ?? audioIndex,
        subtitleIndex: subtitle ?? subtitleIndex,
      ),
    );
  }

  Future<void> _ask(CastCommand command, [Json options = const {}]) {
    _isUnheard = false;
    return stage.tell(jellyfinNamespace, sender.write(command, options, limit: _isLess ? castLessBitrate : null));
  }

  Future<void> _refuse(CastTrouble trouble, String reason) {
    _onTrouble(trouble);
    throw RemoteLinkFailed(RemotePlayerProblem.failed, reason);
  }

  Future<void> _try(Future<void> Function() work) async {
    try {
      await work();
    } on CastException catch (error) {
      if (_left == null && !_isLost) {
        _onTrouble(CastTrouble.unanswered);
      }
      throw RemoteLinkFailed(RemotePlayerProblem.failed, '$error');
    }
  }

  /// Waits until [isSo], but no longer than [limit].
  Future<void> _until(bool Function() isSo, {required Duration limit}) async {
    if (!isSo() && limit > Duration.zero) {
      await _heard.stream.map((_) => isSo()).firstWhere((isSo) => isSo).timeout(limit, onTimeout: () => false);
    }
  }

  // The end

  @override
  void close() => unawaited(leave());

  /// Lets go of the device. What plays there plays on, and with nothing on it is free again, unless [isPageKept].
  /// Completes when nobody speaks with it any more.
  Future<void> leave() => _left ??= _leave();

  bool get isLeft => _left != null;

  Future<void> _leave() async {
    final isFollowed = _onTold != null;
    _onTold = null;
    _onProblem = null;
    if (isFollowed) {
      // What was on before it may have ended already.
      await _beginning;
    }
    if (_overAt case final Duration overAt) {
      await _until(() => _film != null, limit: overAt + remoteGapLimit - _steady());
    }
    _beat?.cancel();
    _later?.cancel();
    if (_isLost || (_film?.isUnderway ?? false)) {
      stage.leave();
      return _onLeft(isDone: false);
    }

    _film = null;
    try {
      // The word may still be on its way.
      await _stopped.timeout(answerLimit);
    } on Exception catch (error) {
      _logger.debug('Could not stop what plays on the Chromecast: $error');
      stage.leave();
      return _onLeft(isDone: false);
    }

    final until = _steady() + castReportLimit;
    await _reported.timeout(castReportLimit, onTimeout: () {});
    if (_played case final String played) {
      await _awaitReport(played, until: until);
    }
    // A device that hangs does not keep its sign-in.
    await [_onLeft(isDone: true), isPageKept || _isTheirs ? Future.sync(stage.leave) : stage.clear()].wait;
  }

  /// The page tells the server where a title stopped after it has told us, and has to be let in for that. Returns whether
  /// the server knows of it. Nobody waits here for one that does not answer.
  Future<bool> _awaitReport(String id, {required Duration until}) async {
    while (_steady() < until) {
      final isOn = await _server.isOn(id).timeout(until - _steady(), onTimeout: () => null);
      if (isOn != true) {
        return isOn == false;
      }

      await Future<void>.delayed(castReportInterval);
    }
    return false;
  }
}

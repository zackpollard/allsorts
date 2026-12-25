import 'dart:async';

import 'package:cast/cast.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/item_facts.dart';
import '../playback/play_queue.dart';
import '../playback/playback.dart';
import '../playback/player.dart';
import '../ports.dart';
import 'cast_news.dart';
import 'cast_page.dart';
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

  /// Whether less of it was thought of, because nothing came.
  bool isWeighed = false;

  /// Whether it got anywhere.
  bool hasMoved = false;

  /// Where somebody wants it to be, until it has got there or has gone on without that for a while.
  ({Duration place, Duration until})? jump;

  bool get isTaken => takenAt != null;

  /// Whether it comes without us.
  bool get isUnderway => isTaken || toldAt != null;
}

/// To Jellyfin's page on a Chromecast, with no server in between.
///
/// The page is told what to play and does the rest with the server itself, so it plays on without us.
class CastLink implements RemoteLink {
  /// [isReported] asks the server whether it knows that a title does not play there any more, and [findRate] how many
  /// bits per second a version of a title has. [onLeft] hears that the device is let go of, and whether it is done with:
  /// nothing plays there that was sent from here.
  CastLink({
    required this.device,
    required CastStage Function({
      required void Function(CastMessage message) onSaid,
      required void Function(CastChange change) onChanged,
    })
    openStage,
    required Future<bool> Function(String itemId) isReported,
    required Future<int?> Function(String itemId, {String? sourceId}) findRate,
    required void Function(CastStep step) onStep,
    required void Function(CastTrouble trouble) onTrouble,
    required void Function(List<BaseItemDto> items) onSent,
    required Future<void> Function({required bool isDone}) onLeft,
    required Duration Function() steady,
    required Logger logger,
  }) : _isReported = isReported,
       _findRate = findRate,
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
  final Future<bool> Function(String itemId) _isReported;
  final Future<int?> Function(String itemId, {String? sourceId}) _findRate;
  final void Function(CastStep step) _onStep;
  final void Function(CastTrouble trouble) _onTrouble;
  final void Function(List<BaseItemDto> items) _onSent;
  final Future<void> Function({required bool isDone}) _onLeft;
  final Duration Function() _steady;
  final Logger _logger;
  late final CastStage stage;

  /// Set before anything is asked of the page.
  late CastSender sender;

  /// When the device was chosen, for the first film, as whoever waits for that waits since then.
  Duration? askedAt;

  RemoteListener? _onTold;
  void Function(RemotePlayerProblem problem)? _onProblem;

  /// What the page says. Another one when the page is.
  CastPlaying _playing = CastPlaying();
  Duration? _spokeAt;

  /// When the page last said where the film is. It does not do that while the line is cut.
  Duration _placedAt = Duration.zero;
  Duration? _idleSince;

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

  /// Completes when the page was told to play [_film], or never will be.
  Future<void> _beginning = Future.value();

  /// When something was over there. The page may be about to go on with what only it knows.
  Duration? _overAt;

  /// A title that nobody wants any more, but that the page may still begin.
  String? _unwanted;

  /// The last title of ours that the page had on.
  String? _played;
  Future<void> _stopped = Future.value();
  Timer? _beat;

  /// When it was last told how the device is, what that was apart from the place, and what tells the place later.
  Duration? _toldAt;
  Object? _told;
  Timer? _later;

  /// The line is cut for now. What is said waits, so nothing is said twice meanwhile.
  bool _isAway = false;

  /// Whether the page is still to hear us on this line. It says how it is only to whoever spoke last.
  bool _isUnheard = false;
  bool _isLost = false;
  Future<void>? _left;

  bool get _isMoving => _playing.phase == CastPhase.playing || _playing.phase == CastPhase.paused;

  /// Somebody else has something on.
  bool get _isTheirs => _playing.phase != CastPhase.idle && !_isOurs;

  /// Whether what is on was sent from here. Then our token is in its address, unless that leads past the server.
  bool get _isOurs => switch (_playing.address) {
    final String address when _keys.hasMatch(address) => address.contains(sender.token),
    final String _ => _items.any((item) => item.id == _playing.itemId),
    null => false,
  };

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

  Duration _placeOf(_Film film) =>
      film.jump?.place ??
      switch (_playing.place) {
        final Duration place when film.isTaken && _playing.phase == CastPhase.playing => place + _steady() - _placedAt,
        final Duration place when film.isTaken => place,
        _ => film.from,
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
    final CastPlaying(:hasSpoken, :phase) = _playing;
    if (!_playing.hear(message)) {
      return;
    }

    if (!hasSpoken) {
      _spokeAt = _steady();
    }
    if (_playing.phase == CastPhase.idle && phase != CastPhase.idle) {
      _idleSince = _steady();
    }
    if (_playing.isPlaceNew) {
      _placedAt = _steady();
    }
    _follow();
    _heard.add(null);
    _tell();
  }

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
    if (id == _unwanted && _isOurs) {
      return unawaited(_ask(CastCommand.stop).onError<CastException>((_, _) {}));
    }

    if (film != null && film.isUnderway && id == _items[film.index].id) {
      film.takenAt = _steady();
      return;
    }

    if (film != null && !film.isTaken) {
      // From before it heard what it should play.
      return;
    }

    _film = _isOurs ? _findNext(id) : null;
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
    return _Film(_index, from: _playing.start, tracks: const TrackChoice(), since: now)..takenAt = now;
  }

  void _onIdle() {
    final film = _film;
    if (film == null || !film.isTaken || _playing.end == CastEnd.replaced) {
      return;
    }

    final isBroken = _playing.end == CastEnd.failed;
    if (!isBroken && film.hasMoved) {
      return _onOver(film);
    }

    if (!isBroken && _due.contains(_items[film.index].id)) {
      // Told twice, it begins twice.
      film.takenAt = null;
      return;
    }

    _fail(film.since == null || film.hasMoved ? CastTrouble.stopped : CastTrouble.gaveUp);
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
      case CastChange.away:
        _isAway = true;
        _onStep(CastStep.connecting);
      case CastChange.back:
        _isAway = false;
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
    _playing = CastPlaying();
    _film = _begun = _spokeAt = null;
    // With nothing on, the page is only put there again for the next film.
    hadFilm ? _lose() : null;
  }

  void _lose() {
    _onProblem?.call(RemotePlayerProblem.gone);
    _onTrouble(CastTrouble.gone);
  }

  /// Asks what is on. Changes nothing there.
  Future<void> look() async => stage.hasPage ? await stage.askPlayer({'type': 'GET_STATUS'}) : null;

  /// From now on the page tells us, and not whoever spoke with it before. It hears that from us once its film moves:
  /// over one that does not, it would lay what it shows with nothing on.
  Future<void> greet() {
    _isUnheard = true;
    return look();
  }

  /// Puts the page there if it is not. Nothing is told by one that was, so it is asked.
  Future<void> launch() async {
    await stage.launch();
    if (!_playing.hasSpoken) {
      stage.askPlayer({'type': 'GET_STATUS'}).ignore();
    }
  }

  /// Goes on with what was sent before, when it is on. Returns whether it is. Between two titles nothing is for a moment,
  /// so [patience] is how long to wait for the next one.
  Future<bool> join(List<BaseItemDto> items, {required Duration patience}) async {
    _items = items;
    _index = -1;
    if (!await stage.join()) {
      return false;
    }

    await stage.askPlayer({'type': 'GET_STATUS'});
    await _until(() => _film != null, limit: patience);
    return _film != null;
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
    final film = _film = _Film(start, from: from, tracks: tracks, since: since ?? askedAt ?? _steady());
    _items = part;
    _index = start;
    _unwanted = askedAt = null;
    since == null ? _onStep(CastStep.starting) : null;
    final work = _send(film);
    _beginning = work.onError((_, _) {});
    return work;
  }

  Future<void> _send(_Film film) async {
    _tell();
    try {
      await launch();
      await _until(() => _playing.hasSpoken, limit: castAgainInterval);
      await _makeRoom(film);
      // Something else may have been asked for meanwhile.
      if (_film == film) {
        _onSent(_items);
        await _tellToPlay(film);
        _wait();
      }
    } on CastException {
      if (_film == film) {
        _film = null;
        _tell();
        rethrow;
      }
    }
  }

  /// Ends what is on. Without a moment to itself after that, the page lays what it shows with nothing on over the next
  /// film.
  Future<void> _makeRoom(_Film film) async {
    await _end();
    await _settle();
    if (_film == film && _playing.phase != CastPhase.idle) {
      // Meanwhile it has begun with what it was told before.
      await _end();
      await _settle();
    }
  }

  Future<void> _settle() async {
    if (_idleSince case final Duration since when _steady() - since < castSettle) {
      await Future<void>.delayed(since + castSettle - _steady());
    }
  }

  Future<void> _end() async {
    if (_playing.phase == CastPhase.idle) {
      return _unwanted == null ? null : _ask(CastCommand.stop);
    }

    // What someone else has on is none of the page's business with our token.
    _isOurs
        ? await _ask(CastCommand.stop)
        : stage.askPlayer({'type': 'STOP', 'mediaSessionId': _playing.session}).ignore();
    await _until(() => _playing.phase == CastPhase.idle, limit: castStopLimit);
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
    if (film.takenAt case final Duration takenAt) {
      // One that has moved waits for the network, and goes on by itself.
      if (!film.isWeighed && !film.hasMoved && now - takenAt >= castLessDelay && now - since >= castLessDelay) {
        film.isWeighed = true;
        _try(() => _tryLess(film)).ignore();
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
          ? _giveUp(CastTrouble.unanswered)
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

  Future<void> _tryLess(_Film film) async {
    if (_isLess || sender.bitrate <= castLessBitrate) {
      return;
    }

    final tracks = _tracksOf(film);
    final rate = await _findRate(_items[film.index].id!, sourceId: tracks.sourceId);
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
    _onStep(CastStep.ready);
    _tell();
    _stopped = _end()..ignore();
    // Whoever wants to go on elsewhere does not wait for a line that is cut.
    return _stopped.timeout(castStopLimit, onTimeout: () {});
  }

  /// Nobody wants to see any more what was on or should have been.
  void _withdraw() {
    final film = _film;
    final id = film == null || film.isTaken ? null : _items[film.index].id;
    // The page may still be on its way to it, and hears no stop until it is there.
    _unwanted = _due.contains(id) ? id : null;
    _film = _overAt = null;
  }

  /// Shows the wish at once. The page is faster by itself than with everything sent anew.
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

    if (!film.isTaken) {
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

    if (!film.isTaken) {
      return _begin(_items, film.index, from: position, tracks: film.tracks);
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
    _onSent(_items);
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
  Future<void> _choose({int? audio, int? subtitle}) async {
    final film = _film;
    if (film == null) {
      return;
    }

    if (film.isTaken) {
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

  /// Lets go of the device. What plays there plays on, and with nothing on it is free again. Completes when nobody
  /// speaks with it any more.
  Future<void> leave() => _left ??= _leave();

  bool get isLeft => _left != null;

  Future<void> _leave() async {
    final isFollowed = _onTold != null;
    _onTold = null;
    _onProblem = null;
    if (isFollowed && _film?.isUnderway == false) {
      // What was on before it has ended already.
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

    await _awaitReport();
    // A device that hangs does not keep its sign-in.
    await [_onLeft(isDone: true), _isTheirs ? Future.sync(stage.leave) : stage.clear()].wait;
  }

  /// The page tells the server where a film stopped after it has told us, and has to be let in for that.
  Future<void> _awaitReport() async {
    final played = _played;
    final end = _steady() + castReportLimit;
    while (played != null && _steady() < end) {
      final isReported = await _isReported(played).timeout(end - _steady(), onTimeout: () => true);
      if (isReported) {
        return;
      }

      await Future<void>.delayed(castReportInterval);
    }
  }
}

import 'dart:async';
import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/item_facts.dart';
import '../library/library.dart';
import '../observable.dart';
import '../playback/play_queue.dart';
import '../playback/playback.dart';
import '../playback/playback_director.dart';
import '../playback/player.dart';
import '../ports.dart';
import 'other_controls.dart';
import 'remote_commands.dart';
import 'remote_link.dart';

/// What another device plays, as far as that is known.
class RemoteQueue {
  const RemoteQueue({this.items = const [], this.index = 0, this.isWhole = true});

  final List<BaseItemDto> items;
  final int index;

  /// False when all that is known is what plays. Newer servers do not say what a device has in its queue, and what comes
  /// after it is only known here when it was sent from here.
  final bool isWhole;
}

/// What a device has on, and how far it has got with it.
typedef RemotePlace = ({RemoteQueue queue, Duration position, TrackChoice tracks});

/// Something asked for that the device has not confirmed yet.
class _Wish {
  const _Wish(this.value, this.until);

  final Object value;
  final Duration until;
}

/// The player of another device, controlled from here.
///
/// The server takes about a second to say what came of a request. Until then this shows what was asked for,
/// so that a button does not seem to do nothing.
class RemotePlayer implements PlaybackDirector {
  RemotePlayer({
    required RemoteLink link,
    required Library library,
    required SessionInfoDto session,
    required Duration Function() steady,
    required Logger logger,
    required void Function() onStarted,
    required void Function(RemotePlayerProblem problem) onProblem,
    bool Function()? isPocketed,
  }) : session = Observable(session),
       _link = link,
       _library = library,
       _steady = steady,
       _logger = logger,
       _isPocketed = isPocketed,
       _onStarted = onStarted,
       _onProblem = onProblem {
    receive(session);
  }

  static const _buttons = {
    RemoteButton.up: GeneralCommandType.moveUp,
    RemoteButton.down: GeneralCommandType.moveDown,
    RemoteButton.left: GeneralCommandType.moveLeft,
    RemoteButton.right: GeneralCommandType.moveRight,
    RemoteButton.select: GeneralCommandType.select,
    RemoteButton.back: GeneralCommandType.back,
    RemoteButton.channelUp: GeneralCommandType.channelUp,
    RemoteButton.channelDown: GeneralCommandType.channelDown,
  };
  static const _places = {
    Place.home: GeneralCommandType.goHome,
    Place.search: GeneralCommandType.goToSearch,
    Place.settings: GeneralCommandType.goToSettings,
    Place.guide: GeneralCommandType.guide,
  };

  final RemoteLink _link;
  final Library _library;
  final Duration Function() _steady;
  final Logger _logger;

  /// See `RemoteDevices.isPocketed`. Null where nobody carries this around.
  final bool Function()? _isPocketed;
  final void Function() _onStarted;
  final void Function(RemotePlayerProblem problem) _onProblem;

  /// What is known about the device, with the latest wishes filled in.
  final Observable<SessionInfoDto> session;
  final queue = Observable(const RemoteQueue());

  final _wishes = <String, _Wish>{};

  /// What was sent from here, for a server that names no queue. See [RemoteQueue.isWhole].
  List<BaseItemDto> _sent = const [];
  final _known = <String?, BaseItemDto>{};
  final _asked = <String>{};

  Duration _place = Duration.zero;
  Duration _placedAt = Duration.zero;

  /// Set while the device may not have got to where it was sent.
  Duration? _seekUntil;

  /// What it was told to play, until it does or should have. Without an ID that is nothing.
  ({String? id, Duration until})? _start;

  /// What the server said last, and when.
  late SessionInfoDto _told = session.value;
  Duration _toldAt = Duration.zero;
  bool _isHeld = false;
  Timer? _gap;

  /// Running while something was asked for. The server says nothing when the device does nothing.
  Timer? _silence;

  /// What is still to be typed there.
  String? _text;
  bool _isTyping = false;

  /// Counts what it was told to play, or to stop. Only the last of that is to be shown.
  int _requests = 0;
  RemotePlace? _lastPlace;

  String get name => session.value.deviceName ?? '';

  BaseItemDto? get item => session.value.nowPlayingItem;

  PlayerStateInfo get playState => session.value.playState ?? const PlayerStateInfo({});

  bool get isPlaying => item != null && !(playState.isPaused ?? false);

  /// Whether what it has on does not move yet, although nobody has paused it.
  bool get isWaiting => _start != null || _isHeld;

  bool get isChannel => item?.type == BaseItemKind.tvChannel;

  Duration get duration => item?.runtime ?? Duration.zero;

  /// Moves by itself between two messages of the server.
  Duration get position {
    final place = isPlaying && !isWaiting ? _place + _steady() - _placedAt : _place;
    return duration > Duration.zero && place > duration ? duration : place;
  }

  TrackChoice get tracks => TrackChoice(
    sourceId: playState.mediaSourceId,
    audioIndex: playState.audioStreamIndex,
    subtitleIndex: playState.subtitleStreamIndex,
  );

  /// What is on, or what was before the device gave it up. Null when nothing ever was. A channel is only ever where it is.
  RemotePlace? get place => item == null
      ? _lastPlace
      : (queue: queue.value, position: duration == Duration.zero ? Duration.zero : position, tracks: tracks);

  bool can(GeneralCommandType command) => session.value.supportedCommands.contains(command);

  List<MediaStream> get audioStreams => _streams(MediaStreamType.audio);

  List<MediaStream> get subtitleStreams => _streams(MediaStreamType.subtitle);

  List<MediaStream> _streams(MediaStreamType type) => [...?item?.mediaStreams.where((stream) => stream.type == type)];

  /// Hears from now on what the device does.
  void follow() => _link.follow(onTold: receive, onProblem: _onProblem);

  void receive(SessionInfoDto fresh, {bool isHeld = false}) {
    // What moved until now has got this far.
    _put(position);
    _isHeld = isHeld || fresh.nowPlayingItem == null;
    _told = fresh;
    _toldAt = _steady();
    _review();
  }

  /// Takes over what the server said last, unless the device can still be on its way elsewhere.
  void _review() {
    final now = _steady();
    final playing = _told.nowPlayingItem;
    if (_start case (:final id, :final until) when now < until && playing?.id != id) {
      return _awaitWord(until - now);
    }

    final isPocketed = _isPocketed?.call() ?? false;
    final isLate = isPocketed && _start?.id != null;
    if ((_start == null || isLate) && item != null && playing == null) {
      if (_gap == null) {
        _gap = Timer(isLate || isPocketed && hasNext ? remoteNextLimit : remoteGapLimit, _accept);
        // It stands still until then.
        session.value = SessionInfoDto({...session.value.json});
      }
      return;
    }

    _accept();
  }

  /// Somebody looks at the app from now on, or nobody does. With nothing on there, that decides how long to wait.
  void noteSight() {
    if (_gap case final Timer gap) {
      gap.cancel();
      _gap = null;
      _review();
    }
  }

  void _awaitWord(Duration limit) => _silence ??= Timer(limit, () {
    _silence = null;
    _review();
  });

  /// Nobody watches this any more.
  void close() {
    _link.close();
    _gap?.cancel();
    _silence?.cancel();
  }

  void _accept() {
    final now = _steady();
    _gap?.cancel();
    _gap = null;
    _start = null;
    _lastPlace = this.place;
    final play = _told.playState?.json ?? const <String, Object?>{};
    if (_told.nowPlayingItem?.id != item?.id) {
      _wishes.clear();
      _seekUntil = null;
    }
    _wishes.removeWhere((field, wish) => wish.until <= now || play[field] == wish.value);

    final isRunning = _told.nowPlayingItem != null && !(_told.playState?.isPaused ?? false) && !_isHeld;
    final place = (_told.playState?.positionTicks ?? 0).ticks + (isRunning ? now - _toldAt : Duration.zero);
    final isUnderway = _seekUntil != null && now < _seekUntil! && (place - position).abs() > remoteSeekTolerance;
    if (!isUnderway) {
      _put(place);
      _seekUntil = null;
    }
    session.value = SessionInfoDto({
      ..._told.json,
      'NowPlayingItem': ?_complete(_told.nowPlayingItem),
      'PlayState': {...play, for (final MapEntry(:key, :value) in _wishes.entries) key: value.value},
    });
    _followQueue();
    if (_wishes.isNotEmpty || _seekUntil != null) {
      _awaitWord(remoteSilenceLimit);
    }
  }

  void _put(Duration place) {
    _place = place;
    _placedAt = _steady();
  }

  /// Shows [fields] of the state of the player as if the device had done it already.
  void _expect(Map<String, Object> fields) {
    _put(position);
    for (final MapEntry(:key, :value) in fields.entries) {
      _wishes[key] = _Wish(value, _steady() + remoteAnswerLimit);
    }
    session.value = SessionInfoDto({
      ...session.value.json,
      'PlayState': {...playState.json, ...fields},
    });
    _awaitWord(remoteSilenceLimit);
  }

  /// Returns whether the server passed it on, which is not to say that the device can play it.
  @override
  Future<bool> play(
    List<BaseItemDto> items, {
    required int start,
    Duration from = Duration.zero,
    TrackChoice tracks = const TrackChoice(),
    bool isShuffled = false,
  }) async {
    // Shuffled here, because a request to shuffle can get there before the queue does.
    final (part, index) = isShuffled
        ? (
            [
              items[start],
              ...([...items]..removeAt(start))..shuffle(),
            ].take(remoteQueueLimit).toList(),
            0,
          )
        : takeAround(items, start, limit: remoteQueueLimit);
    final request = ++_requests;
    _learn(part);
    final isTaken =
        await _ask(() => _link.play(part, start: index, from: from, tracks: tracks)) && request == _requests;
    if (isTaken) {
      _sent = part;
      _showStart(part[index], from);
      _onStarted();
    }
    return isTaken;
  }

  void _learn(List<BaseItemDto> items) {
    for (final item in items) {
      _known[item.id] = item;
      _asked.add(item.id!);
    }
  }

  void _showStart(BaseItemDto? item, Duration from) {
    _gap?.cancel();
    _gap = null;
    _wishes.clear();
    _seekUntil = null;
    _start = (id: item?.id, until: _steady() + remoteStartLimit);
    _silence?.cancel();
    _silence = null;
    _awaitWord(remoteStartLimit);
    _put(from);
    session.value = SessionInfoDto({
      ...session.value.json,
      'NowPlayingItem': item?.json,
      'NowPlayingQueue': const <Object>[],
      'PlayState': {...playState.json, 'IsPaused': false, 'CanSeek': item?.runtime != null},
    });
    _followQueue();
  }

  /// Sending everything once more is the only way to get to another place in the queue.
  Future<void> jumpTo(int index) => play(queue.value.items, start: index);

  @override
  Future<void> unpause() => _control(PlaystateCommand.unpause, expect: {'IsPaused': false});

  @override
  Future<void> pause() => _control(PlaystateCommand.pause, expect: {'IsPaused': true});

  Future<void> togglePause() => isPlaying ? pause() : unpause();

  Future<void> stop() {
    _requests++;
    final request = _control(PlaystateCommand.stop);
    _showStart(null, Duration.zero);
    return request;
  }

  /// On a channel this goes to the one after it.
  Future<void> next() => _step(PlaystateCommand.nextTrack, RemoteButton.channelUp);

  Future<void> previous() => _step(PlaystateCommand.previousTrack, RemoteButton.channelDown);

  Future<void> _step(PlaystateCommand command, RemoteButton button) =>
      isChannel && can(_buttons[button]!) ? press(button) : _control(command);

  @override
  Future<void> seekTo(Duration position) {
    final last = duration > Duration.zero && position > duration ? duration : position;
    _put(last.isNegative ? Duration.zero : last);
    _seekUntil = _steady() + remoteAnswerLimit;
    _awaitWord(remoteSilenceLimit);
    return _ask(() => _link.seekTo(_place));
  }

  Future<void> seekBy(Duration offset) => seekTo(position + offset);

  Future<void> selectAudio(int index) =>
      _obey(GeneralCommandType.setAudioStreamIndex, arguments: {'Index': index}, expect: {'AudioStreamIndex': index});

  /// Null for none.
  Future<void> selectSubtitle(int? index) => _obey(
    GeneralCommandType.setSubtitleStreamIndex,
    arguments: {'Index': index ?? noSubtitles},
    expect: {'SubtitleStreamIndex': index ?? noSubtitles},
  );

  int get volume => playState.volumeLevel ?? PlaybackVolume.highest;

  Future<void> changeVolume(int step) => setVolume((volume + step).clamp(0, PlaybackVolume.highest));

  Future<void> setVolume(int level) => _obey(
    GeneralCommandType.setVolume,
    arguments: {'Volume': level},
    expect: {'VolumeLevel': level, 'IsMuted': false},
  );

  Future<void> toggleMute() {
    final isMuted = !(playState.isMuted ?? false);
    return _obey(isMuted ? GeneralCommandType.mute : GeneralCommandType.unmute, expect: {'IsMuted': isMuted});
  }

  @override
  Future<void> setRepeat(RepeatMode repeat) => _obey(
    GeneralCommandType.setRepeatMode,
    arguments: {'RepeatMode': repeat.value},
    expect: {'RepeatMode': repeat.value},
  );

  @override
  Future<void> setOrder(PlaybackOrder order) {
    final isShuffled = order == PlaybackOrder.shuffle;
    // Whatever order that gives is known only to the device.
    _sent = isShuffled ? const [] : _sent;
    return _obey(
      GeneralCommandType.setShuffleQueue,
      arguments: {'ShuffleMode': isShuffled ? 'Shuffle' : 'Sorted'},
      expect: {'PlaybackOrder': order.value},
    );
  }

  Future<void> press(RemoteButton button) => _obey(_buttons[button]!);

  Future<void> open(Place place) => _obey(_places[place]!);

  /// Puts text into the field that is open there, in place of what it has. One text at a time is on its way, or an older
  /// one could come last. Of those that come meanwhile only the newest follows it.
  Future<void> type(String text) async {
    _text = text;
    if (_isTyping) {
      return;
    }

    _isTyping = true;
    for (var next = _text; next != null; next = _text) {
      _text = null;
      await _obey(GeneralCommandType.sendString, arguments: {'String': next});
    }
    _isTyping = false;
  }

  /// Shows a message there until someone has read it.
  Future<void> tell(String text, {required String title}) =>
      _obey(GeneralCommandType.displayMessage, arguments: {'Header': title, 'Text': text});

  @override
  Future<void> add(List<BaseItemDto> items, {required bool isNext}) async {
    if (item == null) {
      await play(items, start: 0);
      return;
    }

    final part = [...items.take(remoteQueueLimit)];
    _learn(part);
    final isTaken = await _ask(() => _link.add(part, isNext: isNext));
    if (isTaken && _sent.isNotEmpty) {
      _sent = [..._sent]..insertAll(isNext ? queue.value.index + 1 : _sent.length, part);
      _followQueue();
    }
  }

  // The rest is about the queue here, which is empty while another device plays.

  @override
  Future<void> goTo(QueueEntry entry) async {}

  @override
  Future<void> onEnded() async {}

  @override
  Future<void> remove(String entryId) async {}

  @override
  Future<void> keepCurrent() async {}

  @override
  Future<void> move(String entryId, int to) async {}

  Future<void> _control(PlaystateCommand command, {Map<String, Object> expect = const {}}) {
    _start = null;
    _expect(expect);
    return _ask(() => _link.control(command));
  }

  Future<void> _obey(
    GeneralCommandType command, {
    Map<String, Object> arguments = const {},
    Map<String, Object> expect = const {},
  }) {
    _expect(expect);
    return _ask(() => _link.obey(command, arguments));
  }

  Future<bool> _ask(Future<void> Function() request) async {
    try {
      await request();
      return true;
    } on RemoteLinkFailed catch (error) {
      _logger.debug('The other device was not told: $error');
      _revert();
      _onProblem(error.problem);
      return false;
    }
  }

  /// Shows again what the server said, without what was asked for.
  void _revert() {
    _wishes.clear();
    _seekUntil = null;
    _accept();
  }

  /// With what was learnt about it since. A Chromecast says neither whose a title is nor what its picture is.
  Map<String, Object?>? _complete(BaseItemDto? item) => item == null ? null : {...?_known[item.id]?.json, ...item.json};

  void _followQueue() {
    final playing = item;
    if (playing == null) {
      queue.value = const RemoteQueue();
      return;
    }

    final named = session.value.nowPlayingQueue;
    if (named.isNotEmpty) {
      final byEntry = named.indexWhere((entry) => entry.playlistItemId == session.value.playlistItemId);
      final index = byEntry < 0 ? named.indexWhere((entry) => entry.id == playing.id) : byEntry;
      _show([for (final entry in named) _known[entry.id] ??= BaseItemDto.of(id: entry.id)], index);
      unawaited(_learnNames(named, index));
      return;
    }

    bool isPlaying(BaseItemDto item) => item.id == playing.id;
    // The same song can be in there twice, and the later one is more likely.
    final later = _sent.indexWhere(isPlaying, queue.value.index);
    final index = later < 0 ? _sent.indexWhere(isPlaying) : later;
    index < 0 ? _show([playing], 0, isWhole: false) : _show(_sent, index);
  }

  void _show(List<BaseItemDto> items, int index, {bool isWhole = true}) {
    final shown = queue.value;
    final isSame =
        shown.index == index &&
        shown.isWhole == isWhole &&
        shown.items.length == items.length &&
        items.indexed.every(
          (entry) => entry.$2.id == shown.items[entry.$1].id && entry.$2.name == shown.items[entry.$1].name,
        );
    if (!isSame) {
      queue.value = RemoteQueue(items: items, index: max(0, index), isWhole: isWhole);
    }
  }

  /// The server sends only IDs. Asks for those around the current one.
  Future<void> _learnNames(List<QueueItem> named, int index) async {
    final (near, _) = takeAround(named, index);
    final unknown = [
      for (final entry in near)
        if (_asked.add(entry.id!)) entry.id!,
    ];
    if (unknown.isEmpty) {
      return;
    }

    try {
      for (final item in await _library.getItems(unknown)) {
        _known[item.id!] = item;
      }
      session.value = SessionInfoDto({...session.value.json, 'NowPlayingItem': ?_complete(item)});
      _followQueue();
    } on Exception catch (error) {
      _logger.debug('Could not look up the queue of the other device: $error');
      _asked.removeAll(unknown);
    }
  }
}

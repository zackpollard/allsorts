import 'dart:async';
import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../accounts/profile.dart';
import '../constants.dart';
import '../library/item_facts.dart';
import '../library/library.dart';
import '../playback/playback.dart';
import '../playback/player.dart';
import '../playback/queue_player.dart';
import '../ports.dart';
import '../realtime/server_events.dart';

enum RemoteButton { up, down, left, right, select, back, channelUp, channelDown }

/// The parts of the app that others can ask for by name.
enum Place { home, search, settings }

class RemoteMessage {
  const RemoteMessage({required this.text, this.title, this.duration});

  final String? title;
  final String text;

  /// Null when it stays until someone has read it.
  final Duration? duration;
}

/// What the screens do for someone who controls this app from another device.
abstract interface class RemoteScreen {
  /// As if pressed on the remote in the room. Returns whether anything used it.
  bool press(RemoteButton button);

  /// Replaces what stands in the text field someone is typing in, if there is one.
  void type(String text);

  void open(Place place);

  void show(BaseItemDto item);

  void tell(RemoteMessage message);

  /// The sound was changed from afar, where nobody in the room sees why.
  void showVolume(PlaybackVolume volume);

  /// What was asked for cannot be done.
  void explain(RemoteProblem problem);
}

enum RemoteProblem {
  /// Nothing that was sent can be played by the person signed in here.
  notAllowed,
  noTrailer,
  failed,
}

/// Lets phones and other apps control this one: tells the server what we can do, and does what they ask.
class RemoteCommands {
  RemoteCommands({
    required JellyfinClient client,
    required ServerEvents events,
    required QueuePlayer player,
    required Library library,
    required Profile profile,
    required Logger logger,
  }) : _client = client,
       _events = events,
       _player = player,
       _library = library,
       _profile = profile,
       _logger = logger;

  /// Senders show only the buttons for these. Play, pause, stop and seek need no mention.
  static const supported = [
    GeneralCommandType.moveUp,
    GeneralCommandType.moveDown,
    GeneralCommandType.moveLeft,
    GeneralCommandType.moveRight,
    GeneralCommandType.select,
    GeneralCommandType.back,
    GeneralCommandType.sendString,
    GeneralCommandType.goHome,
    GeneralCommandType.goToSettings,
    GeneralCommandType.goToSearch,
    GeneralCommandType.volumeUp,
    GeneralCommandType.volumeDown,
    GeneralCommandType.mute,
    GeneralCommandType.unmute,
    GeneralCommandType.toggleMute,
    GeneralCommandType.setVolume,
    GeneralCommandType.setAudioStreamIndex,
    GeneralCommandType.setSubtitleStreamIndex,
    GeneralCommandType.setMaxStreamingBitrate,
    GeneralCommandType.setRepeatMode,
    GeneralCommandType.setShuffleQueue,
    GeneralCommandType.setPlaybackOrder,
    GeneralCommandType.displayContent,
    GeneralCommandType.displayMessage,
    GeneralCommandType.channelUp,
    GeneralCommandType.channelDown,
    GeneralCommandType.playTrailers,
  ];

  static const _volumeStep = 5;

  final JellyfinClient _client;
  final ServerEvents _events;
  final QueuePlayer _player;
  final Library _library;
  final Profile _profile;
  final Logger _logger;

  RemoteScreen? _screen;
  List<void Function()> _stops = const [];

  /// Each line to the server is told once what we can do. Older attempts give up.
  int _line = 0;

  /// Counts what was asked for, so that a slow answer to an old wish does not replace a newer one.
  int _wishes = 0;

  Playback get _playback => _player.playback;

  void start(RemoteScreen screen) {
    _screen = screen;
    _stops = [
      _events.isConnected.listen((_) => unawaited(_announce())),
      for (final (type, handle) in [
        (SessionMessageType.play, (ServerEvent event) => _play(PlayRequest(event.fields))),
        (SessionMessageType.playstate, (ServerEvent event) => _control(PlaystateRequest(event.fields))),
        (SessionMessageType.generalCommand, (ServerEvent event) => _obey(GeneralCommand(event.fields))),
      ])
        _listen(type, handle),
    ];
    unawaited(_announce());
  }

  void stop() {
    _line++;
    _screen = null;
    for (final stop in _stops) {
      stop();
    }
  }

  void Function() _listen(SessionMessageType type, Future<void> Function(ServerEvent) handle) {
    final subscription = _events.on(type).listen((event) async {
      try {
        await handle(event);
      } on Exception catch (error, stack) {
        _logger.error('${event.type.value} from another device failed', error, stack);
        _screen?.explain(RemoteProblem.failed);
      }
    });
    return () => unawaited(subscription.cancel());
  }

  /// The server forgets this when it restarts, and answers the first requests after that with an error.
  Future<void> _announce() async {
    final line = ++_line;
    while (line == _line && _events.isConnected.value) {
      try {
        return await _client.session.postFullCapabilities(
          body: ClientCapabilitiesDto.of(
            playableMediaTypes: [MediaType.video, MediaType.audio],
            supportedCommands: supported,
            supportsMediaControl: true,
            supportsPersistentIdentifier: true,
          ),
        );
      } on Exception catch (error) {
        _logger.debug('Could not say what this device can do: $error');
      }
      await Future<void>.delayed(announceRetryInterval);
    }
  }

  Future<void> _play(PlayRequest request) async {
    if (request.itemIds.isEmpty) {
      return;
    }

    switch (request.playCommand) {
      case PlayCommand.playNext:
        await _add(request.itemIds, isNext: true);
      case PlayCommand.playLast:
        await _add(request.itemIds, isNext: false);
      case _:
        await _playNow(request);
    }
  }

  Future<void> _playNow(PlayRequest request) async {
    final wish = ++_wishes;
    final asked = request.itemIds;
    final wanted = (request.startIndex ?? 0).clamp(0, asked.length - 1);
    // Whole libraries can be sent. The server spelled them out, so take the part around the start.
    final first = (wanted - queueLimit ~/ 2).clamp(0, max<int>(0, asked.length - queueLimit));
    final ids = [...asked.skip(first).take(queueLimit)];
    final items = await _library.getItems(ids);
    if (wish != _wishes) {
      return;
    }

    if (items.isEmpty) {
      _screen?.explain(RemoteProblem.notAllowed);
      return;
    }

    final found = {for (final item in items) item.id};
    final before = ids.take(wanted - first).where(found.contains).length;
    await _player.playAll(
      items,
      start: min(before, items.length - 1),
      from: (request.startPositionTicks ?? 0).ticks,
      tracks: TrackChoice(
        sourceId: request.mediaSourceId,
        audioIndex: request.audioStreamIndex,
        subtitleIndex: request.subtitleStreamIndex,
      ),
    );
  }

  Future<void> _add(List<String> ids, {required bool isNext}) async {
    final items = await _library.getItems([...ids.take(queueLimit)]);
    if (_player.isIdle && _player.director == null) {
      return _player.playAll(items);
    }

    isNext ? _player.queue.addNext(items) : _player.queue.add(items);
  }

  Future<void> _control(PlaystateRequest request) async {
    if (_player.isIdle) {
      return;
    }

    switch (request.command) {
      case PlaystateCommand.stop:
        await _player.stop();
      case PlaystateCommand.pause:
        await _player.pause();
      case PlaystateCommand.unpause:
        await _player.unpause();
      case PlaystateCommand.playPause:
        await _player.togglePause();
      case PlaystateCommand.seek:
        await _player.seekTo((request.seekPositionTicks ?? 0).ticks);
      case PlaystateCommand.nextTrack:
        await _player.next();
      case PlaystateCommand.previousTrack:
        await _player.previous();
      case PlaystateCommand.rewind:
        await _player.seekBy(-_readSkip('skipBackLength', initial: '10000'));
      case PlaystateCommand.fastForward:
        await _player.seekBy(_readSkip('skipForwardLength', initial: '30000'));
    }
  }

  /// The official apps keep these in milliseconds, for every app of this person.
  Duration _readSkip(String key, {required String initial}) =>
      Duration(milliseconds: int.tryParse(_profile.custom(key, initial: initial).value) ?? int.parse(initial));

  Future<void> _obey(GeneralCommand command) async {
    String read(String argument) => '${command.arguments?[argument] ?? ''}';

    switch (command.name) {
      case GeneralCommandType.moveUp:
        _screen?.press(RemoteButton.up);
      case GeneralCommandType.moveDown:
        _screen?.press(RemoteButton.down);
      case GeneralCommandType.moveLeft:
        _screen?.press(RemoteButton.left);
      case GeneralCommandType.moveRight:
        _screen?.press(RemoteButton.right);
      case GeneralCommandType.select:
        _screen?.press(RemoteButton.select);
      case GeneralCommandType.back:
        _screen?.press(RemoteButton.back);
      case GeneralCommandType.channelUp:
        await _changeChannel(RemoteButton.channelUp, _player.next);
      case GeneralCommandType.channelDown:
        await _changeChannel(RemoteButton.channelDown, _player.previous);
      case GeneralCommandType.sendString:
        _screen?.type(read('String'));
      case GeneralCommandType.goHome:
        _screen?.open(Place.home);
      case GeneralCommandType.goToSearch:
        _screen?.open(Place.search);
      case GeneralCommandType.goToSettings:
        _screen?.open(Place.settings);
      case GeneralCommandType.displayContent:
        await _show(read('ItemId'));
      case GeneralCommandType.displayMessage:
        _tell(title: read('Header'), text: read('Text'), milliseconds: int.tryParse(read('TimeoutMs')) ?? 0);
      case GeneralCommandType.playTrailers:
        await _playTrailers(read('ItemId'));
      case GeneralCommandType.volumeUp:
        await _setLevel(_playback.volume.value.level + _volumeStep);
      case GeneralCommandType.volumeDown:
        await _setLevel(_playback.volume.value.level - _volumeStep);
      case GeneralCommandType.setVolume:
        await _setLevel(int.tryParse(read('Volume')) ?? _playback.volume.value.level);
      case GeneralCommandType.mute:
        await _setMuted(isMuted: true);
      case GeneralCommandType.unmute:
        await _setMuted(isMuted: false);
      case GeneralCommandType.toggleMute:
        await _setMuted(isMuted: !_playback.volume.value.isMuted);
      case GeneralCommandType.setAudioStreamIndex:
        await _selectAudio(int.tryParse(read('Index')));
      case GeneralCommandType.setSubtitleStreamIndex:
        await _selectSubtitle(int.tryParse(read('Index')));
      case GeneralCommandType.setMaxStreamingBitrate:
        await _setQuality(int.tryParse(read('Bitrate')));
      case GeneralCommandType.setRepeatMode:
        _setRepeat(RepeatMode(read('RepeatMode')));
      case GeneralCommandType.setShuffleQueue:
        _setOrder(isShuffled: read('ShuffleMode') == 'Shuffle');
      case GeneralCommandType.setPlaybackOrder:
        _setOrder(isShuffled: read('PlaybackOrder') == PlaybackOrder.shuffle.value);
      case final GeneralCommandType? other:
        _logger.debug('Not something we do: ${other?.value}');
    }
  }

  /// Where nothing on screen changes channels, these go through the queue as in the official app.
  Future<void> _changeChannel(RemoteButton button, Future<void> Function() orElse) async {
    if (!(_screen?.press(button) ?? false) && !_player.isIdle) {
      await orElse();
    }
  }

  /// Never in front of a video: whoever is browsing on the phone may not be the one watching.
  Future<void> _show(String itemId) async {
    if (itemId.isEmpty || _isShowingVideo) {
      return;
    }

    final wish = ++_wishes;
    final item = await _library.getItem(itemId);
    if (wish == _wishes && !_isShowingVideo) {
      _screen?.show(item);
    }
  }

  bool get _isShowingVideo => !_player.isIdle && _player.state.value.item?.mediaType != MediaType.audio;

  void _tell({required String title, required String text, required int milliseconds}) {
    if (text.isEmpty && title.isEmpty) {
      return;
    }

    _screen?.tell(
      RemoteMessage(
        title: title.isEmpty ? null : title,
        text: text,
        duration: milliseconds > 0 ? Duration(milliseconds: milliseconds) : null,
      ),
    );
  }

  Future<void> _playTrailers(String itemId) async {
    final wish = ++_wishes;
    final trailers = await _client.library.getLocalTrailers(itemId: itemId);
    if (wish != _wishes) {
      return;
    }

    trailers.isEmpty ? _screen?.explain(RemoteProblem.noTrailer) : await _player.playAll(trailers);
  }

  Future<void> _setLevel(int level) => _setVolume(PlaybackVolume(level: level.clamp(0, PlaybackVolume.highest)));

  Future<void> _setMuted({required bool isMuted}) =>
      _setVolume(PlaybackVolume(level: _playback.volume.value.level, isMuted: isMuted));

  Future<void> _setVolume(PlaybackVolume volume) async {
    if (_player.isIdle) {
      return;
    }

    _screen?.showVolume(volume);
    await _playback.setVolume(volume);
  }

  Future<void> _selectAudio(int? index) async {
    if (_playback.state.value.audioStreams.any((stream) => stream.index == index)) {
      await _playback.selectAudio(index!);
    }
  }

  Future<void> _selectSubtitle(int? index) async {
    if (index == null || _player.isIdle) {
      return;
    }

    final isKnown = _playback.state.value.subtitleStreams.any((stream) => stream.index == index);
    if (index < 0 || isKnown) {
      await _playback.selectSubtitle(isKnown ? index : null);
    }
  }

  Future<void> _setQuality(int? bitrate) async {
    if (!_player.isIdle) {
      await _playback.setMaxBitrate(bitrate == null || bitrate <= 0 ? null : bitrate);
    }
  }

  void _setRepeat(RepeatMode repeat) {
    if (const [RepeatMode.repeatNone, RepeatMode.repeatAll, RepeatMode.repeatOne].contains(repeat)) {
      _player.queue.setRepeat(repeat);
    }
  }

  void _setOrder({required bool isShuffled}) =>
      _player.queue.setOrder(isShuffled ? PlaybackOrder.shuffle : PlaybackOrder.defaultValue);
}

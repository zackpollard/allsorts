import 'dart:async';
import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../accounts/profile.dart';
import '../constants.dart';
import '../library/item_facts.dart';
import '../library/library.dart';
import '../playback/play_queue.dart';
import '../playback/playback.dart';
import '../playback/player.dart';
import '../playback/queue_player.dart';
import '../playback/viewing_settings.dart';
import '../ports.dart';
import '../realtime/server_events.dart';
import '../retry.dart';

enum RemoteButton { up, down, left, right, select, back, channelUp, channelDown }

/// The parts of the app that others can ask for by name.
enum Place { home, search, discover, settings }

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

  /// Counts the pages asked for, so that a slow answer to an old wish does not replace a newer one.
  int _pages = 0;
  final _announcement = Retry();

  Playback get _playback => _player.playback;

  void start(RemoteScreen screen) {
    _screen = screen;
    _stops = [
      _events.isConnected.listen((_) => _announce()),
      for (final (type, handle) in [
        (SessionMessageType.play, (ServerEvent event) => _play(PlayRequest(event.fields))),
        (SessionMessageType.playstate, (ServerEvent event) => _control(PlaystateRequest(event.fields))),
        (SessionMessageType.generalCommand, (ServerEvent event) => _obey(GeneralCommand(event.fields))),
      ])
        _listen(type, handle),
    ];
    _announce();
  }

  void stop() {
    _screen = null;
    for (final stop in _stops) {
      stop();
    }
    _announcement.cancel();
  }

  void Function() _listen(SessionMessageType type, Future<void> Function(ServerEvent) handle) {
    final subscription = _events.on(type).listen((event) async {
      _player.noteActivity();
      try {
        await handle(event);
      } on Exception catch (error, stack) {
        _logger.error('${event.type.value} from another device failed', error, stack);
        _screen?.explain(RemoteProblem.failed);
      }
    });
    return () => unawaited(subscription.cancel());
  }

  /// The server forgets this when it restarts. Phones do not find this device before it knows.
  void _announce() => _events.isConnected.value ? _announcement.begin(_tellAbilities) : _announcement.cancel();

  Future<bool> _tellAbilities() async {
    try {
      await _client.session.postFullCapabilities(
        body: ClientCapabilitiesDto.of(
          playableMediaTypes: [MediaType.video, MediaType.audio],
          supportedCommands: supported,
          supportsMediaControl: true,
          supportsPersistentIdentifier: true,
        ),
      );
      return true;
    } on Exception catch (error, stack) {
      _logger.error('Could not say what this device can do', error, stack);
      return false;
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
    final asked = _player.ask();
    final sent = request.itemIds;
    // Whole libraries can be sent, and the server spells them out.
    final (ids, wanted) = takeAround(sent, (request.startIndex ?? 0).clamp(0, sent.length - 1));
    final items = await _library.getItems(ids);
    if (asked != _player.asked.value) {
      return;
    }

    if (items.isEmpty) {
      _screen?.explain(RemoteProblem.notAllowed);
      return;
    }

    final found = {for (final item in items) item.id};
    final before = ids.take(wanted).where(found.contains).length;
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
    final asked = _player.asked.value;
    final items = await _library.getItems([...ids.take(queueLimit)]);
    if (items.isEmpty) {
      _screen?.explain(RemoteProblem.notAllowed);
      return;
    }

    if (_player.isIdle && _player.director == null) {
      return asked == _player.asked.value ? _player.playAll(items) : null;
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
        await _player.seekBy(-_profile.skipBackLength);
      case PlaystateCommand.fastForward:
        await _player.seekBy(_profile.skipForwardLength);
    }
  }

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

  /// Never in front of a video: whoever is browsing on the phone may not be the one watching. Nor in place of
  /// what was asked to play since.
  Future<void> _show(String itemId) async {
    if (itemId.isEmpty || _isShowingVideo) {
      return;
    }

    final wish = (++_pages, _player.asked.value);
    final item = await _library.getItem(itemId);
    if (wish == (_pages, _player.asked.value) && !_isShowingVideo) {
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
    final asked = _player.ask();
    final trailers = await _client.library.getLocalTrailers(itemId: itemId);
    if (asked != _player.asked.value) {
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

  /// What has ended would start again with another track or quality, where nothing on screen shows it.
  bool get _isOpen => _player.state.value.phase == QueuePhase.open;

  Future<void> _selectAudio(int? index) async {
    if (_isOpen && _playback.state.value.audioStreams.any((stream) => stream.index == index)) {
      await _player.selectAudio(index!);
    }
  }

  Future<void> _selectSubtitle(int? index) async {
    if (index == null || !_isOpen) {
      return;
    }

    final isKnown = _playback.state.value.subtitleStreams.any((stream) => stream.index == index);
    if (index < 0 || isKnown) {
      await _player.selectSubtitle(isKnown ? index : null);
    }
  }

  Future<void> _setQuality(int? bitrate) async {
    if (_isOpen) {
      await _player.setQuality(bitrate == null || bitrate <= 0 ? null : bitrate);
    }
  }

  void _setRepeat(RepeatMode repeat) {
    const known = [RepeatMode.repeatNone, RepeatMode.repeatAll, RepeatMode.repeatOne];
    if (!_player.isIdle && known.contains(repeat)) {
      _player.queue.setRepeat(repeat);
    }
  }

  void _setOrder({required bool isShuffled}) {
    if (!_player.isIdle) {
      _player.queue.setOrder(isShuffled ? PlaybackOrder.shuffle : PlaybackOrder.defaultValue);
    }
  }
}

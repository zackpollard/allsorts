import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart' hide RepeatMode;
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/load_view.dart';
import '../../components/room.dart';
import '../../components/stay_awake.dart';
import '../../components/toasts.dart';
import '../../components/volume.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../item_menu.dart';
import '../player/offer_view.dart';
import '../player/playing_choices.dart';
import '../unnoted.dart';
import 'cover.dart';
import 'lyrics_panel.dart';
import 'music_menu.dart';
import 'music_settings.dart';
import 'queue_panel.dart';
import 'transport.dart';

/// Why the music stopped.
String describeMusicFailure(Session session) =>
    switch ((session.player.state.value.failure, session.player.playback.state.value.problem)) {
      (final PlaybackNotAllowed failure, _) => describeError(failure),
      (final ServerUnreachable failure, _) => describeError(failure),
      (null, PlaybackProblem.serverUnreachable) => t('error_server_unreachable'),
      (null, PlaybackProblem.notAllowed) => t('player_error_not_allowed'),
      (null, PlaybackProblem.noPlayer) => t('player_error_missing', {'app': appName}),
      _ => t('music_error_unplayable'),
    };

/// What stands next to the cover.
enum _Side { none, lyrics, queue }

/// What someone is listening to: its cover, its words or the queue, and everything that can be done about it.
class NowPlayingScreen extends StatefulWidget {
  const NowPlayingScreen({super.key, required this.song});

  /// What plays as this comes up. It may be over before anybody sees the first of it, where the app is out of sight.
  final BaseItemDto song;

  @override
  State<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends State<NowPlayingScreen> {
  static const _timelineWidth = 1040.0;
  static const _titleWidth = 560.0;
  static const _sideWidth = 350.0;

  /// The most of a narrow page that this takes.
  static const _sideShare = 0.4;

  late final Session _session = SessionScope.of(context);
  late final MusicPlayer _music = _session.music;
  late final QueuePlayer _player = _session.player;
  late final PlayQueue _queue = _player.queue;
  late final Setting<bool> _isShowingLyrics = _session.preferences.isShowingLyrics;
  late final List<void Function()> _stops;
  final _queueNode = FocusNode();
  final _lyricsNode = FocusNode();
  final _timelineNode = FocusNode();
  final _buttonsNode = FocusNode();
  final _offerNode = FocusNode();
  bool _hasQueue = false;

  /// More time before the sleep timer stops the music.
  SleepOffer? _offer;

  /// Stays when the music is over, for as long as this screen takes to go away.
  late BaseItemDto _song = _music.song.value ?? widget.song;

  bool get _hasLyrics => _song.hasLyrics ?? false;

  /// Else it is an audiobook, which nobody wants shuffled or repeated, but some want faster.
  bool get _isSong => _song.isSong;

  _Side get _side => switch (null) {
    _ when _hasQueue => _Side.queue,
    _ when _hasLyrics && _isShowingLyrics.value => _Side.lyrics,
    _ => _Side.none,
  };

  /// Null while there is nothing to go into, such as lyrics that are still on their way.
  FocusNode? get _sideNode => switch (_side) {
    _Side.queue => _queueNode,
    _Side.lyrics when _music.lyrics.value != null => _lyricsNode,
    _ => null,
  };

  @override
  void initState() {
    super.initState();
    _stops = [
      _music.song.listen((song) => _refresh(song)),
      _music.lyrics.listen((_) => _refresh()),
      _isShowingLyrics.listen((_) => _refresh()),
      _queue.state.listen((_) => _refresh()),
      _player.state.listen((_) => _refresh()),
      _player.chapters.listen((_) => _refresh()),
      _player.offer.listen((_) => _refresh()),
      _player.isPictureHidden.listen((_) => _refresh()),
      _player.playback.state.listen((_) => _refresh()),
      _player.playback.notices.listen(_onNotice).cancel,
      ServicesScope.of(context).idle.protect(musicRestDelay),
    ];
  }

  @override
  void dispose() {
    for (final stop in _stops) {
      stop();
    }
    for (final node in [_queueNode, _lyricsNode, _timelineNode, _buttonsNode, _offerNode]) {
      node.dispose();
    }
    super.dispose();
  }

  void _refresh([BaseItemDto? song]) {
    final offer = _player.offer.value;
    final isOfferNew = _offer == null && offer is SleepOffer;
    _offer = offer is SleepOffer ? offer : null;
    setState(() => _song = song ?? _song);
    // What the remote was in may be gone, because the next song has no lyrics.
    final isLost =
        [_queueNode, _lyricsNode].any((node) => node.hasFocus && node != _sideNode) ||
        (_offerNode.hasFocus && _offer == null);
    if (isLost) {
      _buttonsNode.requestFocus();
    }
    // Whoever is half asleep has one key to press.
    if (isOfferNew && (ModalRoute.of(context)?.isCurrent ?? false)) {
      _offerNode.requestFocus();
    }
  }

  void _onNotice(PlaybackNotice notice) {
    if (notice == PlaybackNotice.speedRefused) {
      ServicesScope.of(context).toasts.show(Toast(t('player_notice_speed'), subject: 'player'));
    }
  }

  void _toggleQueue() {
    _hasQueue = !_hasQueue;
    _refresh();
  }

  /// Also puts the queue away, because there is room for one of them.
  void _toggleLyrics() {
    _isShowingLyrics.value = _hasQueue || !_isShowingLyrics.value;
    _hasQueue = false;
    _refresh();
  }

  void _toggleShuffle() => _queue.setOrder(
    _queue.state.value.order == PlaybackOrder.shuffle ? PlaybackOrder.defaultValue : PlaybackOrder.shuffle,
  );

  void _changeRepeat() => _queue.setRepeat(_queue.state.value.repeat.after);

  Future<void> _showMore() => showItemMenu(
    context,
    _song,
    pageId: _song.id,
    special: [
      if (_isSong) ItemAction(label: t('instant_mix'), icon: AppIcons.mix, onSelect: () => _music.playMix(_song)),
      ...wholeQueueActions(context),
      ItemAction(
        label: [t('sleep_timer'), ?describeSleep(context)].join('  ·  '),
        icon: AppIcons.sleep,
        onSelect: () => chooseSleep(context),
      ),
      if (_session.canGoUnnoted)
        ItemAction(
          label: '${t('unnoted')}  ·  ${t(_player.isUnnoted.value ? 'on' : 'off')}',
          icon: AppIcons.visibilityOff,
          onSelect: () => switchUnnoted(context),
        ),
      ItemAction(label: t('music_settings'), icon: AppIcons.volume, onSelect: () => openMusicSettings(context)),
      ItemAction(label: t(_isSong ? 'music_stop' : 'stop'), icon: AppIcons.stop, onSelect: _player.stop),
    ],
  );

  List<TransportButton> _buttons() {
    final queue = _queue.state.value;
    final isShuffled = queue.order == PlaybackOrder.shuffle;
    final (repeat, repeatIcon) = switch (queue.repeat) {
      RepeatMode.repeatAll => (t('repeat_all'), AppIcons.repeat),
      RepeatMode.repeatOne => (t('repeat_song'), AppIcons.repeatOne),
      _ => (t('repeat_off'), AppIcons.repeat),
    };
    final PlaybackState(:phase, :speed) = _player.playback.state.value;
    final isPaused = phase == PlaybackPhase.paused || _music.hasFailed;
    return [
      if (_isSong)
        TransportButton(
          label: _hasLyrics ? t('lyrics') : t('lyrics_none'),
          icon: AppIcons.lyrics,
          isOn: _side == _Side.lyrics,
          isFaint: !_hasLyrics,
          onSelect: _hasLyrics ? _toggleLyrics : () {},
        ),
      if (!_isSong && _player.chapters.value.length > 1)
        TransportButton(
          label: t('chapters'),
          icon: AppIcons.chapters,
          onSelect: () => unawaited(chooseChapter(context)),
        ),
      // What somebody has listened to in a car, once they are out of it or parked.
      if (_player.canWatch) TransportButton(label: t('watch'), icon: AppIcons.movie, onSelect: _player.watch),
      TransportButton(label: t('queue'), icon: AppIcons.queue, isOn: _hasQueue, onSelect: _toggleQueue),
      if (_isSong)
        TransportButton(
          label: t(isShuffled ? 'shuffle_on' : 'shuffle_off'),
          icon: AppIcons.shuffle,
          isOn: isShuffled,
          onSelect: _toggleShuffle,
        ),
      TransportButton(
        label: t(_isSong ? 'previous_song' : 'previous'),
        icon: AppIcons.previous,
        onSelect: () => unawaited(_player.previous()),
      ),
      TransportButton(
        label: t(isPaused ? 'play' : 'pause'),
        icon: isPaused ? AppIcons.play : AppIcons.pause,
        isMain: true,
        isBusy: _isWaiting,
        onSelect: () => unawaited(_music.togglePause()),
      ),
      TransportButton(
        label: t(_isSong ? 'next_song' : 'next'),
        icon: AppIcons.next,
        isFaint: queue.after == null,
        onSelect: () => unawaited(_player.next()),
      ),
      if (_isSong)
        TransportButton(
          label: repeat,
          icon: repeatIcon,
          isOn: queue.repeat != RepeatMode.repeatNone,
          onSelect: _changeRepeat,
        ),
      if (!_isSong && canChooseSpeed(context))
        TransportButton(
          label: speed == 1 ? t('speed') : '${t('speed')}  ·  ${describeSpeed(speed)}',
          icon: AppIcons.speed,
          isOn: speed != 1,
          onSelect: () => unawaited(chooseSpeed(context)),
        ),
      TransportButton(
        label: t(_song.isFavorite ? 'favorite_remove' : 'favorite_add'),
        icon: _song.isFavorite ? AppIcons.favorite : AppIcons.favoriteBorder,
        isOn: _song.isFavorite,
        onSelect: () => unawaited(_music.toggleFavorite()),
      ),
      TransportButton(label: t('more'), icon: AppIcons.more, onSelect: () => unawaited(_showMore())),
    ];
  }

  bool get _isWaiting {
    final playing = _player.playback.state.value;
    final isLoading = playing.phase == PlaybackPhase.loading || _player.state.value.phase == QueuePhase.loading;
    return !_music.hasFailed && (isLoading || playing.isStalled);
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.up when _buttonsNode.hasFocus:
        _timelineNode.requestFocus();
      case RemoteKey.up when _timelineNode.hasFocus && _offer != null:
        _offerNode.requestFocus();
      case RemoteKey.up when _timelineNode.hasFocus || _offerNode.hasFocus:
        _sideNode?.requestFocus();
      case RemoteKey.down when _timelineNode.hasFocus:
        _buttonsNode.requestFocus();
      case RemoteKey.down when !_buttonsNode.hasFocus:
        _timelineNode.requestFocus();
      // Many remotes have no other keys for this.
      case RemoteKey.channelUp when !press.isRepeat:
        unawaited(_player.next());
      case RemoteKey.channelDown when !press.isRepeat:
        unawaited(_player.previous());
      case _:
        return false;
    }
    return true;
  }

  bool get _isLow => Room.of(context).isLow;

  double get _gap => _isLow ? 8 : 18;

  EdgeInsets get _margins => Room.sidesOf(context, top: 44, bottom: _isLow ? 10 : 22);

  /// In a wide window the buttons are in the middle, and the volume has room beside them.
  double get _volumeRoom =>
      ServicesScope.of(context).platform.hasVolume && !Room.of(context).isWide ? VolumeControl.width + 14 : 0;

  @override
  Widget build(BuildContext context) => Directionality(
    // Time runs from left to right in every language.
    textDirection: TextDirection.ltr,
    child: RemoteArea(
      canFocus: false,
      onPress: _onPress,
      child: Stack(
        fit: StackFit.expand,
        children: [
          CoverGlow(artwork: _song.poster),
          Padding(
            padding: _margins,
            child: Column(
              children: [
                Expanded(
                  child: AnimatedSwitcher(duration: backdropFade, child: _buildStage()),
                ),
                SizedBox(height: _gap),
                SizedBox(
                  width: _timelineWidth,
                  child: SongTimeline(
                    player: _player,
                    focusNode: _timelineNode,
                    onSelect: () => unawaited(_music.togglePause()),
                  ),
                ),
                SizedBox(height: _gap - 4),
                Padding(
                  padding: EdgeInsets.only(right: _volumeRoom),
                  child: TransportRow(focusNode: _buttonsNode, buttons: _buttons()),
                ),
              ],
            ),
          ),
          if (ServicesScope.of(context).platform.hasVolume)
            // In line with the buttons.
            Positioned(
              right: _margins.right,
              bottom: _margins.bottom + 42,
              child: VolumeControl(player: _player),
            ),
          if (_offer case final SleepOffer offer)
            Positioned(
              top: _margins.top,
              left: _margins.left,
              right: _margins.right,
              child: OfferView(
                offer: offer,
                focusNode: _offerNode,
                onAccept: () => unawaited(_player.acceptOffer()),
                onDismiss: _player.dismissOffer,
              ),
            ),
        ],
      ),
    ),
  );

  Widget _buildStage() {
    final side = _side;
    final canvas = MediaQuery.sizeOf(context);
    final title = _Title(song: _song, line: _describeState(), isBig: side == _Side.none && !_isLow);
    if (side == _Side.none) {
      return Row(
        key: ValueKey(side),
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 60,
        children: [
          Cover(
            item: _song,
            size: _coverSize(
              430,
              canvas: canvas,
              room: max(canvas.width / 4, canvas.width - _margins.horizontal - 60 - _titleWidth),
            ),
          ),
          Flexible(
            child: SizedBox(width: _titleWidth, child: title),
          ),
        ],
      );
    }

    final cover = _coverSize(_sideWidth, canvas: canvas, room: canvas.width / 3);
    return Row(
      key: ValueKey(side),
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 64,
      children: [
        SizedBox(
          width: max(min(_sideWidth, canvas.width * _sideShare), cover),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 20,
            children: [
              if (cover > 0) Cover(item: _song, size: cover),
              title,
            ],
          ),
        ),
        Expanded(child: side == _Side.queue ? _buildQueue() : _buildLyrics()),
      ],
    );
  }

  /// [usual] on a TV. A lower or higher canvas takes from the cover or gives to it, as far as there is [room] beside
  /// the words.
  static double _coverSize(double usual, {required Size canvas, required double room}) =>
      min(usual + canvas.height - Sizes.canvas.height, min(usual * 2, room));

  Widget _buildQueue() => QueuePanel(
    player: _player,
    focusNode: _queueNode,
    onSelect: (entry) => unawaited(_player.goTo(entry)),
    onLeave: _buttonsNode.requestFocus,
  );

  Widget _buildLyrics() => switch (_music.lyrics.value) {
    null => const SizedBox.expand(),
    final lyrics => StayAwake(
      limit: musicRestDelay,
      child: LyricsPanel(
        key: ObjectKey(lyrics),
        lyrics: lyrics,
        player: _player,
        focusNode: _lyricsNode,
        onLeave: _buttonsNode.requestFocus,
      ),
    ),
  };

  /// What went wrong, else how it sounds.
  ({String text, bool isProblem}) _describeState() {
    if (_music.hasFailed) {
      return (text: describeMusicFailure(_session), isProblem: true);
    }

    final playing = _player.playback.state.value;
    final audio = playing.audioStreams.firstOrNull;
    return (
      text: [
        if (audio != null) ...formatAudio(audio),
        if (playing.method == PlayMethod.transcode) t('music_converted'),
      ].join('   '),
      isProblem: false,
    );
  }
}

class _Title extends StatelessWidget {
  const _Title({required this.song, required this.line, required this.isBig});

  final BaseItemDto song;
  final ({String text, bool isProblem}) line;

  /// With nothing else beside the cover there is room for big letters.
  final bool isBig;

  @override
  Widget build(BuildContext context) {
    final album = [
      // An audiobook in one file is called what its folder is called.
      if (song.album case final String album when album != song.name || song.isSong) album,
      if (song.productionYear case final int year) '$year',
    ].join(' · ');
    return Column(
      mainAxisAlignment: isBig ? MainAxisAlignment.center : MainAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: isBig ? 10 : 4,
      children: [
        _text(
          song.name ?? '',
          isBig ? TextStyles.display : TextStyles.title.copyWith(fontSize: 26),
          lines: isBig ? 3 : 1,
        ),
        if (song.playedLine.isNotEmpty) _text(song.playedLine, isBig ? TextStyles.title : TextStyles.heading),
        if (album.isNotEmpty) _text(album, isBig ? TextStyles.heading : TextStyles.label, color: Palette.textMuted),
        if (line.text.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: isBig ? 14 : 2),
            child: Row(
              spacing: 10,
              children: [
                if (line.isProblem) const Icon(AppIcons.error, size: 22, color: Palette.text),
                Flexible(child: _text(line.text, line.isProblem ? TextStyles.label : TextStyles.small, lines: 2)),
                const UnnotedSign(),
              ],
            ),
          ),
      ],
    );
  }

  Widget _text(String text, TextStyle style, {int lines = 1, Color? color}) => Text(
    text,
    style: color == null ? style : style.copyWith(color: color),
    maxLines: lines,
    overflow: TextOverflow.ellipsis,
  );
}

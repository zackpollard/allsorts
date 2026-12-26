import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart' hide RepeatMode;
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../../components/edges.dart';
import '../../components/hand_button.dart';
import '../../components/load_view.dart';
import '../../components/observe.dart';
import '../../components/room.dart';
import '../../components/spoken_heading.dart';
import '../../components/stay_awake.dart';
import '../../components/toasts.dart';
import '../../components/volume.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../platform/platform.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../item_menu.dart';
import '../player/hand_buttons.dart';
import '../player/offer_view.dart';
import '../player/playing_choices.dart';
import '../remote/device_panel.dart';
import '../unnoted.dart';
import 'cover.dart';
import 'lyrics_panel.dart';
import 'music_menu.dart';
import 'music_settings.dart';
import 'queue_panel.dart';
import 'thumb_page.dart';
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

  late final Services _services = ServicesScope.of(context);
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
  final _tilesNode = FocusNode();
  late final _scrubber = Scrubber(player: _player, profile: _session.profile);
  bool _hasQueue = false;

  /// More time before the sleep timer stops the music.
  SleepOffer? _offer;

  /// Stays when the music is over, for as long as this screen takes to go away.
  late BaseItemDto _song = _music.song.value ?? widget.song;

  bool get _hasLyrics => _song.hasLyrics ?? false;

  /// Else it is an audiobook, which nobody wants shuffled or repeated, but some want faster.
  bool get _isSong => _song.isSong;

  PlayingForm get _form => PlayingForm.of(context);

  /// The queue has a sheet of its own where it is not beside the cover.
  _Side get _side => switch (null) {
    _ when _hasQueue && _form == PlayingForm.beside => _Side.queue,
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
      _player.sleep.plan.listen((_) => _refresh()),
      _player.isPictureHidden.listen((_) => _refresh()),
      _player.isUnnoted.listen((_) => _refresh()),
      _player.playback.state.listen((_) => _refresh()),
      _player.playback.notices.listen(_onNotice).cancel,
      if (_services.platform.car?.state case final Observable<CarState> car) car.listen((_) => _refresh()),
      _services.idle.protect(musicRestDelay),
    ];
  }

  @override
  void dispose() {
    for (final stop in _stops) {
      stop();
    }
    for (final node in [_queueNode, _lyricsNode, _timelineNode, _buttonsNode, _offerNode, _tilesNode]) {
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
      _services.toasts.show(Toast(t('player_notice_speed'), subject: 'player'));
    }
  }

  void _toggleQueue() {
    _hasQueue = !_hasQueue;
    _refresh();
  }

  /// Also puts the queue away, because there is room for one of them.
  void _toggleLyrics() {
    _isShowingLyrics.value = _side == _Side.queue || !_isShowingLyrics.value;
    _hasQueue = false;
    _refresh();
  }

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

  /// All of them in one line, as on a TV.
  List<TransportButton> _buttons() => [
    if (_isSong)
      TransportButton(
        label: _hasLyrics ? t('lyrics') : t('lyrics_none'),
        icon: AppIcons.lyrics,
        isOn: _side == _Side.lyrics,
        isFaint: !_hasLyrics,
        onSelect: _hasLyrics ? _toggleLyrics : () {},
      ),
    if (_hasChapters)
      TransportButton(label: t('chapters'), icon: AppIcons.chapters, onSelect: () => unawaited(chooseChapter(context))),
    // What somebody has listened to in a car, once they are out of it or parked.
    if (_session.canAskForPicture)
      TransportButton(label: t('watch'), icon: AppIcons.movie, onSelect: _session.askForPicture),
    TransportButton(label: t('queue'), icon: AppIcons.queue, isOn: _hasQueue, onSelect: _toggleQueue),
    if (_isSong) _shuffleButton,
    ..._middleButtons,
    if (_isSong) _repeatButton,
    if (!_isSong && canChooseSpeed(context))
      TransportButton(
        label: _describeSpeed(),
        icon: AppIcons.speed,
        isOn: _speed != 1,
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

  /// Those that a thumb needs all the time. In a book that is getting back to what one has missed.
  List<TransportButton> _thumbButtons() => _isSong
      ? [_shuffleButton, ..._middleButtons, _repeatButton]
      : [_skipButton(-1), ..._middleButtons, _skipButton(1)];

  /// Whether the buttons beside pause lead to the chapters and files of a book. A finger would hit the way to the start of
  /// all of it by mistake.
  bool get _isByParts => !_isSong && (_form != PlayingForm.beside || _services.platform.atHand.value.touch);

  List<TransportButton> get _middleButtons =>
      !_isByParts || _scrubber.hasParts ? [_previousButton, _pauseButton, _nextButton] : [_pauseButton];

  /// Everything else, below them.
  List<RowAction> _tiles({required bool isIconOnly}) => [
    if (_isSong)
      RowAction(
        isIconOnly: isIconOnly,
        id: 'lyrics',
        label: t(_hasLyrics ? 'lyrics' : 'lyrics_none'),
        word: t(_hasLyrics ? 'lyrics' : 'lyrics_none_word'),
        icon: AppIcons.lyrics,
        isOn: _side == _Side.lyrics,
        isFaint: !_hasLyrics,
        onSelect: _hasLyrics ? _toggleLyrics : () {},
      ),
    if (_session.canAskForPicture)
      RowAction(isIconOnly: isIconOnly, label: t('watch'), icon: AppIcons.movie, onSelect: _session.askForPicture),
    if (_hasChapters)
      RowAction(
        isIconOnly: isIconOnly,
        label: t('chapters'),
        icon: AppIcons.chapters,
        onSelect: () => unawaited(chooseChapter(context)),
      ),
    if (!_isSong && canChooseSpeed(context))
      RowAction(
        isIconOnly: isIconOnly,
        id: 'speed',
        label: _describeSpeed(),
        word: _speed == 1 ? t('speed') : describeSpeed(_speed),
        icon: AppIcons.speed,
        isOn: _speed != 1,
        onSelect: () => unawaited(chooseSpeed(context)),
      ),
    if (_isSong || _queue.state.value.entries.length > 1)
      RowAction(
        isIconOnly: isIconOnly,
        label: t('queue'),
        icon: AppIcons.queue,
        onSelect: () => unawaited(showQueue(context)),
      ),
    // Four signs fit beside each other everywhere, and it is under More as well.
    if (_isSong || !isIconOnly)
      RowAction(
        isIconOnly: isIconOnly,
        label: t('sleep_timer'),
        icon: AppIcons.sleep,
        isOn: _player.sleep.plan.value != null,
        onSelect: () => unawaited(chooseSleep(context)),
      ),
    RowAction(isIconOnly: isIconOnly, label: t('more'), icon: AppIcons.more, onSelect: () => unawaited(_showMore())),
  ];

  bool get _hasChapters => !_isSong && _player.chapters.value.length > 1;

  double get _speed => _player.playback.state.value.speed;

  String _describeSpeed() => _speed == 1 ? t('speed') : '${t('speed')}  ·  ${describeSpeed(_speed)}';

  TransportButton get _shuffleButton {
    final isShuffled = _queue.state.value.isShuffled;
    return TransportButton(
      label: t(isShuffled ? 'shuffle_on' : 'shuffle_off'),
      icon: AppIcons.shuffle,
      isOn: isShuffled,
      onSelect: _queue.toggleShuffle,
    );
  }

  TransportButton get _previousButton => TransportButton(
    label: t(_isSong ? 'previous_song' : 'previous'),
    icon: AppIcons.previous,
    onSelect: _isByParts ? () => _scrubber.moveToPart(-1) : () => unawaited(_player.previous()),
  );

  TransportButton get _pauseButton {
    final isPaused = _player.playback.state.value.phase == PlaybackPhase.paused || _music.hasFailed;
    return TransportButton(
      label: t(isPaused ? 'play' : 'pause'),
      icon: isPaused ? AppIcons.play : AppIcons.pause,
      isMain: true,
      isBusy: _isWaiting,
      onSelect: () => unawaited(_music.togglePause()),
    );
  }

  TransportButton get _nextButton => TransportButton(
    label: t(_isSong ? 'next_song' : 'next'),
    icon: AppIcons.next,
    isFaint: _isByParts ? !_scrubber.hasPartAfter : _queue.state.value.after == null,
    onSelect: _isByParts ? () => _scrubber.moveToPart(1) : () => unawaited(_player.next()),
  );

  TransportButton get _repeatButton {
    final repeat = _queue.state.value.repeat;
    final (:label, :icon) = describeRepeat(repeat);
    return TransportButton(label: label, icon: icon, isOn: repeat != RepeatMode.repeatNone, onSelect: _changeRepeat);
  }

  TransportButton _skipButton(int direction) {
    final Profile(:skipBackLength, :skipForwardLength) = _session.profile;
    final isForward = direction > 0;
    return TransportButton(
      label: t(isForward ? 'skip_forward' : 'skip_back'),
      icon: AppIcons.replay,
      sign: (color) =>
          SkipSign(length: isForward ? skipForwardLength : skipBackLength, isForward: isForward, color: color),
      isFaint: !_player.canSeek,
      onSelect: () => _scrubber.move(direction),
    );
  }

  bool get _isWaiting {
    final playing = _player.playback.state.value;
    final isLoading = playing.phase == PlaybackPhase.loading || _player.state.value.phase == QueuePhase.loading;
    return !_music.hasFailed && (isLoading || playing.isStalled);
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.up when _tilesNode.hasFocus:
        _buttonsNode.requestFocus();
      case RemoteKey.down when _buttonsNode.hasFocus && _tilesNode.context != null:
        _tilesNode.requestFocus();
      case RemoteKey.up when _buttonsNode.hasFocus:
        _timelineNode.requestFocus();
      case RemoteKey.up when _timelineNode.hasFocus && _offer != null:
        _offerNode.requestFocus();
      case RemoteKey.up when _timelineNode.hasFocus || _offerNode.hasFocus:
        _sideNode?.requestFocus();
      case RemoteKey.down when _timelineNode.hasFocus:
        _buttonsNode.requestFocus();
      case RemoteKey.down when !_buttonsNode.hasFocus && !_tilesNode.hasFocus:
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

  EdgeInsets get _margins => Room.sidesOf(context, top: 44, bottom: 22);

  /// In a wide window the buttons are in the middle, and the volume has room beside them.
  double get _volumeRoom => _hasVolume && !Room.of(context).isWide ? VolumeControl.width + 14 : 0;

  bool get _hasVolume => _services.platform.hasVolume;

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
          if (_form == PlayingForm.beside) ..._buildBeside() else _buildForThumb(),
          if (_offer case final SleepOffer offer)
            Positioned(
              top: _form == PlayingForm.upright
                  ? WithinEdges.of(context).top + Room.lineTop + Sizes.corner + 8
                  : _margins.top,
              left: _margins.left,
              // The buttons stay in reach.
              right: _form == PlayingForm.halves ? MediaQuery.sizeOf(context).width / 2 : _margins.right,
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

  Widget _buildTimeline() => SongTimeline(
    player: _player,
    scrubber: _scrubber,
    focusNode: _timelineNode,
    onSelect: () => unawaited(_music.togglePause()),
  );

  Widget _buildButtons(List<TransportButton> Function() buttons, {bool isSpread = false}) => ObserveWhat(
    [_player.playback.position, _scrubber.target],
    read: () => _isByParts && _scrubber.hasPartAfter,
    builder: (_, _) => TransportRow(focusNode: _buttonsNode, buttons: buttons(), isSpread: isSpread),
  );

  Widget _buildForThumb() {
    return ThumbPage(
      form: _form,
      song: _song,
      place: ObserveWhat(
        [_player.playback.position, _player.chapters],
        read: () => (_isSong ? null : _player.chapter?.name) ?? _song.album ?? '',
        builder: (_, place) => PlaceLine(place),
      ),
      note: _note,
      lyrics: _side == _Side.lyrics ? _buildLyrics() : null,
      timeline: _buildTimeline(),
      buttons: _buildButtons(_thumbButtons, isSpread: true),
      tiles: _tiles,
      tilesNode: _tilesNode,
      tools: [
        if (_hasVolume) VolumeControl(player: _player),
        if (_form == PlayingForm.upright)
          HandButton.tool(
            HandTool(icon: AppIcons.cast, label: t('play_on'), onPress: () => unawaited(openDevices(context))),
            size: fingerRoom,
          ),
      ],
      onFavorite: () => unawaited(_music.toggleFavorite()),
    );
  }

  List<Widget> _buildBeside() => [
    Padding(
      padding: _margins,
      child: Column(
        children: [
          Expanded(
            child: AnimatedSwitcher(duration: backdropFade, child: _buildStage()),
          ),
          const SizedBox(height: 18),
          SizedBox(width: _timelineWidth, child: _buildTimeline()),
          const SizedBox(height: 14),
          Padding(
            padding: EdgeInsets.only(right: _volumeRoom),
            child: _buildButtons(_buttons),
          ),
        ],
      ),
    ),
    if (_hasVolume)
      // In line with the buttons.
      Positioned(
        right: _margins.right,
        bottom: _margins.bottom + 42,
        child: VolumeControl(player: _player),
      ),
  ];

  Widget _buildStage() {
    final side = _side;
    final canvas = MediaQuery.sizeOf(context);
    final title = _Title(song: _song, note: _note, sound: _describeSound(), isBig: side == _Side.none);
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

  /// What went wrong, or how there is a picture.
  PlayingNote? get _note => switch (_services.platform.car?.state.value) {
    _ when _music.hasFailed => (text: describeMusicFailure(_session), sign: AppIcons.error),
    CarState.moving when _song.isSoundAlone => (text: t('car_moves'), sign: AppIcons.movie),
    CarState.still || CarState.parked when _session.canAskForPicture => (text: t('car_still'), sign: AppIcons.movie),
    _ => null,
  };

  String _describeSound() {
    final playing = _player.playback.state.value;
    final audio = playing.audioStreams.firstOrNull;
    return [
      if (audio != null) ...formatAudio(audio),
      if (playing.method == PlayMethod.transcode) t('music_converted'),
    ].join('   ');
  }
}

class _Title extends StatelessWidget {
  const _Title({required this.song, required this.note, required this.sound, required this.isBig});

  final BaseItemDto song;
  final PlayingNote? note;

  /// Said where there is nothing else to say.
  final String sound;

  /// With nothing else beside the cover there is room for big letters.
  final bool isBig;

  @override
  Widget build(BuildContext context) {
    final album = song.albumLine;
    return SpokenHeading(
      child: Column(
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
          if (note != null || sound.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: isBig ? 14 : 2),
              child: Row(
                spacing: 10,
                children: [
                  if (note case final PlayingNote note) Icon(note.sign, size: 22, color: Palette.text),
                  Flexible(
                    child: _text(note?.text ?? sound, note == null ? TextStyles.small : TextStyles.label, lines: 2),
                  ),
                  const UnnotedSign(),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _text(String text, TextStyle style, {int lines = 1, Color? color}) => Text(
    text,
    style: color == null ? style : style.copyWith(color: color),
    maxLines: lines,
    overflow: TextOverflow.ellipsis,
  );
}

import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/button_row.dart';
import '../components/load_view.dart';
import '../components/observe.dart';
import '../components/panel.dart';
import '../components/room.dart';
import '../components/spinner.dart';
import '../components/toasts.dart';
import '../components/volume.dart';
import '../components/way_back.dart';
import '../constants.dart';
import '../i18n.dart';
import '../input/hands.dart';
import '../input/remote.dart';
import '../input/tab_stops.dart';
import '../input/wheel.dart';
import '../scope.dart';
import '../theme.dart';
import 'live_tv/live_controls.dart';
import 'live_tv/live_remote.dart';
import 'player/cover.dart';
import 'player/offer_view.dart';
import 'player/pgs_view.dart';
import 'player/playback_info.dart';
import 'player/player_menu.dart';
import 'player/styled_view.dart';
import 'player/subtitle_view.dart';
import 'player/video_clicks.dart';
import 'player_controls.dart';
import 'remote/group_badge.dart';

/// Shows whatever video the player has, and lets the remote control it.
class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key});

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  static final _arrows = {
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
  };

  /// These go on from the button under the mouse.
  static final _onward = {LogicalKeyboardKey.tab, LogicalKeyboardKey.enter, LogicalKeyboardKey.numpadEnter};

  late final Services _services = ServicesScope.of(context);
  late final Session _session = SessionScope.of(context);
  late final QueuePlayer _player = _session.player;
  late final Playback _playback = _player.playback;
  late final Hands? _hands = _services.hands;
  late final bool _hasVolume = _services.platform.hasVolume;
  late final Scrubber _scrubber = Scrubber(player: _player, profile: _session.profile);
  late final PlayerMenu _menu = PlayerMenu(
    session: _session,
    findCapabilities: () => _services.platform.capabilities,
    open: (menu) => unawaited(_openMenu(menu)),
    onPanelGone: () => setState(() => _hasPanel = false),
    say: _say,
    toggleInfo: () => setState(() => _hasInfo = !_hasInfo),
    hasInfo: () => _hasInfo,
  );

  late final LiveRemote _live = LiveRemote(
    session: _session,
    open: (menu) => unawaited(_openMenu(menu)),
    showControls: () => _showControls(_isReady ? _resting : _screen),
    goToControls: () => _goTo(_isReady ? _firstStop : _screen),
  );

  /// Has focus while there is nothing on the screen but the video.
  final _screen = FocusNode();
  final _timeline = FocusNode();
  final _buttons = FocusNode();
  final _offer = FocusNode();
  late final List<void Function()> _stops;
  late final StreamSubscription<PlaybackNotice> _notices;
  Timer? _hide;
  Timer? _offerEnd;
  bool _hasControls = true;
  bool _hasInfo = false;
  bool _hasPanel = false;

  /// Someone went to the offer from the controls. It did not only come up.
  bool _isOfferChosen = false;

  /// A button has focus only because the mouse went over it, or clicked it. Then the arrows are still for the video.
  bool _isPointed = false;

  /// The offer has been there for a while, so it now only shows together with the controls.
  bool _isOfferOld = false;
  bool _isScrubbing = false;
  Offer? _lastOffer;
  bool _wasBehind = false;
  String? _watchedId;
  bool _wasCovered = false;

  QueuePhase get _queuePhase => _player.state.value.phase;

  PlaybackPhase get _phase => _playback.state.value.phase;

  BaseItemDto? get _next => _player.queue.state.value.after?.item;

  /// Something is in front of the video that needs an answer first. Going on to another channel is one.
  bool get _isCovered =>
      !_live.isPassing &&
      (_queuePhase == QueuePhase.upNext || _queuePhase == QueuePhase.failed || _phase == PlaybackPhase.failed);

  /// The video is known, so there is something to control.
  bool get _isReady =>
      _queuePhase == QueuePhase.open &&
      _playback.state.value.item != null &&
      _phase != PlaybackPhase.ended &&
      !_live.isPassing;

  bool get _isOfferShown =>
      _isReady && !_isCovered && !_isScrubbing && _player.offer.value != null && (_hasControls || !_isOfferOld);

  double get _controlsHeight => _live.isOn ? LiveControls.height : PlayerControls.height;

  double get _offerInset =>
      _hasControls ? _controlsHeight : Room.sidesOf(context, bottom: Room.of(context).margin).bottom;

  /// Above whatever else is at the bottom, and beside a menu. A button to skip fits beside the subtitles, except in a
  /// window that is narrower than a TV.
  EdgeInsets get _subtitleInsets {
    final isNarrow = _services.platform.isNear && MediaQuery.sizeOf(context).width < Sizes.canvas.width;
    final offerHeight = switch (_isOfferShown ? _player.offer.value : null) {
      null => 0.0,
      SkipOffer() => isNarrow ? OfferView.skipHeight : 0.0,
      _ => OfferView.cardHeight,
    };
    final bottom = offerHeight > 0 ? _offerInset + offerHeight : (_hasControls ? _controlsHeight : 0.0);
    // Unlike this screen, menus follow the language.
    return EdgeInsetsDirectional.only(
      bottom: bottom,
      end: _hasPanel ? panelWidthIn(context) : 0,
    ).resolve(reading.value.language.isRightToLeft ? TextDirection.rtl : TextDirection.ltr);
  }

  /// Where the remote is while the controls show, unless someone moves on.
  FocusNode get _firstStop => _player.canSeek ? _timeline : _buttons;

  bool get _isAmongControls =>
      _timeline.hasFocus || _buttons.hasFocus && !_isPointed || _hasControls && _offer.hasFocus && _isOfferChosen;

  /// At a desk only keys that mean the controls lead there. Until then up and down are for how loud it is, whatever
  /// brought the controls.
  FocusNode get _resting => _hasVolume && !_isAmongControls ? _besideControls : _firstStop;

  FocusNode get _besideControls => _isOfferShown ? _offer : _screen;

  /// Back first puts away what is over the video, then leaves.
  bool get _canLeave {
    if (_isCovered) {
      return true;
    }

    final hasOverlay = _hasControls ? _phase == PlaybackPhase.playing : _isOfferShown;
    return !hasOverlay && !_isScrubbing && !_hasInfo;
  }

  @override
  void initState() {
    super.initState();
    _watchedId = _findWatchedId();
    _stops = [
      _playback.state.listen(_onPlayback),
      _player.state.listen(_onQueue),
      _player.queue.state.listen((_) => _refresh()),
      _player.chapters.listen((_) => _refresh()),
      _player.offer.listen(_onOffer),
      _session.watch.channel.listen((_) => _followWatched()),
      _session.watch.picks.listen((_) => _closeMenus()),
      _scrubber.target.listen(_onScrub),
      _playback.position.listen((_) => _followBroadcast()),
      _playback.reach.listen((_) => _followBroadcast()),
      if (_hands case final Hands hands) hands.uses.stream.listen((_) => _onHand()).cancel,
    ];
    _notices = _playback.notices.listen(_onNotice);
    // A key that leads there has hidden the pointer before.
    _buttons.addListener(() => _isPointed = _buttons.hasFocus && (_hands?.hasMouse ?? false));
    HardwareKeyboard.instance.addHandler(_onAnyKey);
    _hideSoon();
    _settleFocus();
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onAnyKey);
    for (final stop in _stops) {
      stop();
    }
    unawaited(_notices.cancel());
    _scrubber.cancel();
    for (final timer in [_hide, _offerEnd]) {
      timer?.cancel();
    }
    for (final node in [_screen, _timeline, _buttons, _offer]) {
      node.dispose();
    }
    super.dispose();
  }

  void _refresh() {
    if (_isCovered && !_wasCovered) {
      _closeMenus();
    }
    _wasCovered = _isCovered;
    setState(() {});
    _settleFocus();
  }

  /// Whoever chose something else to watch wants to see it, wherever they did that: on a page over the video, or on
  /// a phone. And tracks and chapters on a menu are those of the last video.
  void _followWatched() {
    final id = _findWatchedId();
    if (id != _watchedId) {
      _watchedId = id;
      _closeMenus();
    }
    _refresh();
  }

  /// The channel someone goes to is known before the player gets there.
  String? _findWatchedId() => _session.watch.channel.value?.id ?? _player.state.value.item?.id;

  /// Also for whatever comes to cover the video, which takes the remote.
  void _closeMenus() {
    final route = ModalRoute.of(context);
    if (route != null && route.isActive && !route.isCurrent) {
      Navigator.of(context).popUntil((other) => other == route);
    }
  }

  void _onPlayback(PlaybackState state) {
    // Paused from elsewhere, or by leaving the app, which takes the picture away as well.
    _hasControls = _hasControls || state.phase == PlaybackPhase.paused;
    _refresh();
    if (state.phase == PlaybackPhase.playing) {
      _hideSoon();
    }
  }

  void _onQueue(QueuePlayerState state) {
    _hasControls = _hasControls || state.phase == QueuePhase.loading;
    _followWatched();
  }

  void _onOffer(Offer? offer) {
    final isSame = switch ((_lastOffer, offer)) {
      (NextOffer(item: final old), NextOffer(:final item)) => old.id == item.id,
      (SleepOffer(), SleepOffer()) => true,
      (final old, final offer) => old == offer,
    };
    _lastOffer = offer;
    if (!isSame) {
      _offerEnd?.cancel();
      _isOfferOld = false;
      if (offer is SkipOffer) {
        _offerEnd = Timer(offerTimeout, () {
          _isOfferOld = true;
          _refresh();
        });
      }
    }
    _refresh();
  }

  /// The way back to live comes and goes with the distance to it.
  void _followBroadcast() {
    if (_playback.isBehind != _wasBehind) {
      _wasBehind = _playback.isBehind;
      _refresh();
    }
  }

  void _onScrub(Duration? target) {
    final isScrubbing = target != null;
    if (isScrubbing != _isScrubbing) {
      _isScrubbing = isScrubbing;
      _refresh();
      _hideSoon();
    }
  }

  void _onNotice(PlaybackNotice notice) => _say(switch (notice) {
    PlaybackNotice.deliveryChanged => t('player_notice_delivery'),
    PlaybackNotice.qualityLowered => t('player_notice_quality'),
    PlaybackNotice.subtitlesSlow => _withWayOut(t('player_notice_subtitles_slow')),
    PlaybackNotice.subtitlesFailed => _withWayOut(t('player_notice_subtitles')),
    PlaybackNotice.speedRefused => t('player_notice_speed'),
    PlaybackNotice.startMissed => t('player_notice_start'),
  });

  String _withWayOut(String notice) =>
      _menu.canDrawInSubtitles ? '$notice. ${t('player_notice_draw_in_subtitles')}' : notice;

  void _say(String text) => _services.toasts.show(Toast(text, subject: 'player'));

  /// Sees every key, also those that a menu or a row of buttons keeps to itself.
  bool _onAnyKey(KeyEvent event) {
    _player.noteActivity();
    if (_isPointed && event is KeyDownEvent) {
      _onKeyWhilePointed(event.logicalKey);
    }
    if (_hasControls) {
      _hideSoon();
    }
    return false;
  }

  void _onKeyWhilePointed(LogicalKeyboardKey key) {
    if (_arrows.contains(key)) {
      _leavePointed();
      // This press is on its way already.
      FocusManager.instance.applyFocusChangesIfNeeded();
    } else if (_onward.contains(key)) {
      _isPointed = false;
    }
  }

  void _leavePointed() {
    if (_isPointed) {
      _besideControls.requestFocus();
    }
  }

  /// The mouse has moved, wherever on the screen that was. Someone who does that wants to see what there is to press. A
  /// finger asks for that on the picture, see [_onClick].
  void _onHand() {
    _player.noteActivity();
    if (!_hasControls && _hands!.hasMouse && (ModalRoute.of(context)?.isCurrent ?? false)) {
      _hasControls = true;
      _refresh();
    }
    _hideSoon();
  }

  void _hideSoon() {
    _hide?.cancel();
    _hide = Timer(controlsTimeout, () {
      final isInFront = ModalRoute.of(context)?.isCurrent ?? false;
      if (_phase == PlaybackPhase.playing && _hasControls && !_isScrubbing && isInFront) {
        _hideControls();
      }
    });
  }

  void _showControls(FocusNode focus) {
    _hasControls = true;
    setState(() {});
    focus.requestFocus();
    _hideSoon();
  }

  /// Someone went there with the keys.
  void _goTo(FocusNode focus) {
    _isOfferChosen = focus == _offer;
    _showControls(focus);
  }

  /// Tab goes round what the arrows reach.
  bool _onTab(TabPress press) {
    if (_isReady && !_isCovered) {
      final places = [_firstStop, if (_player.canSeek) _buttons, if (_isOfferShown) _offer];
      final next = press.from(places.indexWhere((place) => place.hasFocus), count: places.length);
      final place = places[next ?? (press.isForward ? 0 : places.length - 1)];
      _goTo(place);
      enterTabStop(place, press);
    }
    return true;
  }

  void _hideControls() {
    _hasControls = false;
    _isOfferChosen = false;
    _hands?.hideMouse();
    _refresh();
  }

  /// Whatever appears or goes, the remote always has something to hold on to.
  void _settleFocus() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || _isCovered || !(ModalRoute.of(context)?.isCurrent ?? false)) {
      return;
    }

    final hasButtons = _hasControls && _isReady;
    final places = [
      if (_isOfferShown) _offer,
      if (hasButtons) ...[_firstStop, _buttons],
      if (!_isOfferShown && (_hasVolume || !hasButtons)) _screen,
    ];
    if (!places.any((place) => place.hasPrimaryFocus)) {
      (hasButtons ? _resting : places.first).requestFocus();
    }
  });

  Future<void> _openMenu(Future<void> Function(BuildContext context) menu) async {
    setState(() => _hasPanel = true);
    try {
      await menu(context);
    } finally {
      if (mounted) {
        _hasPanel = false;
        _hideSoon();
        _refresh();
      }
    }
  }

  void _onBack() {
    if (_isScrubbing) {
      _scrubber.cancel();
    } else if (_hasControls && _phase == PlaybackPhase.playing) {
      _hideControls();
    } else if (_isOfferShown && !_hasControls) {
      _player.dismissOffer();
    } else {
      _hasInfo = false;
      _refresh();
    }
  }

  bool _onPress(RemotePress press) {
    final isBeside = _hasVolume && !_isAmongControls;
    if (isBeside && !_isCovered && (press.key == RemoteKey.up || press.key == RemoteKey.down)) {
      turnVolume(_services, _player, steps: press.key == RemoteKey.up ? 1 : -1);
      return true;
    }

    final isAtTop = press.key == RemoteKey.up && _timeline.hasFocus;
    if (_live.onPress(press, isBare: isBeside || !_hasControls || !_isReady || _isCovered || isAtTop)) {
      return true;
    }

    if (_isCovered) {
      return false;
    }

    switch (press.key) {
      case RemoteKey.left || RemoteKey.rewind:
        _scrub(-1, press);
      case RemoteKey.right || RemoteKey.forward:
        _scrub(1, press);
      case RemoteKey.down:
        _goTo(_hasControls && _offer.hasFocus ? _firstStop : _buttons);
      case RemoteKey.up:
        _goTo(_isOfferShown && _timeline.hasFocus ? _offer : _firstStop);
      case RemoteKey.select when !press.isRepeat:
        _select(_firstStop);
      case RemoteKey.playPause when !press.isRepeat:
        _showControls(_resting);
        unawaited(_player.togglePause());
      case RemoteKey.play:
        unawaited(_player.unpause());
      case RemoteKey.pause:
        _showControls(_resting);
        unawaited(_player.pause());
      case RemoteKey.stop:
        Navigator.of(context).pop();
      case RemoteKey.next when !press.isRepeat:
        unawaited(_player.next());
      case RemoteKey.previous when !press.isRepeat:
        unawaited(_player.previous());
      case RemoteKey.channelUp when !press.isRepeat:
        _scrubToChapter(1);
      case RemoteKey.channelDown when !press.isRepeat:
        _scrubToChapter(-1);
      case RemoteKey.louder || RemoteKey.quieter || RemoteKey.mute:
        return false;
      case _:
        break;
    }
    return true;
  }

  void _select(FocusNode focus) {
    if (_isScrubbing) {
      _scrubber.confirm();
      return;
    }

    _showControls(focus);
    unawaited(_player.togglePause());
  }

  /// A click on the picture itself.
  /// The controls came with the mouse. With a finger there is nothing before the tap, so that shows and hides them.
  void _onClick() {
    if (_hands!.hasFinger) {
      _hasControls ? _hideControls() : _showControls(_besideControls);
    } else if (_isReady && !_isCovered) {
      _select(_hasVolume ? _besideControls : _firstStop);
    }
  }

  void _scrub(int direction, RemotePress press) {
    if (!_isReady) {
      return;
    }

    _showControls(_resting);
    _scrubber.move(direction, isRepeat: press.isRepeat);
  }

  void _scrubToChapter(int direction) {
    if (_isReady && _player.chapters.value.length > 1) {
      _showControls(_resting);
      _scrubber.moveToChapter(direction);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = _playback.state.value;
    final queue = _player.state.value;
    final offer = _player.offer.value;
    return BackForKeys(
      isKept: !_canLeave,
      isBegun: _isScrubbing,
      onBack: _onBack,
      child: RemoteArea(
        focusNode: _screen,
        isAutofocused: true,
        takesLetters: true,
        onPress: _onPress,
        onTab: _onTab,
        onNumber: _live.isOn ? _live.onNumber : null,
        canBeginWithDash: !_hasVolume,
        child: WheelSteps(
          onStep: _hasVolume ? (direction) => turnVolume(_services, _player, steps: -direction) : null,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Nothing may be painted under this: the video is behind the app.
              _services.platform.buildVideo(context),
              if (_hands != null) VideoClicks(onPress: _onClick, onEnter: _leavePointed),
              if (_isWaiting(state)) const Center(child: Spinner(size: 64)),
              if (_hasInfo && _isReady && !_isCovered)
                PlaybackInfo(playback: _playback, hasControls: _hasControls)
              else
                GroupBadge(group: _session.syncPlay.group, hasControls: _hasControls),
              if (_isCovered) const ColoredBox(color: Palette.scrim),
              // Whoever goes from channel to channel has to see which one it was that failed.
              if (queue.item case final BaseItemDto item when _isCovered ? _live.isOn : _hasControls)
                _live.isOn
                    ? LiveControls(
                        scrubber: _scrubber,
                        timelineNode: _timeline,
                        buttonsNode: _buttons,
                        actionsFor: (programme) => _menu.actionsWith(_live.actionsFor(programme)),
                        isReady: _isReady && !_isCovered,
                      )
                    : PlayerControls(
                        item: item,
                        player: _player,
                        scrubber: _scrubber,
                        timelineNode: _timeline,
                        buttonsNode: _buttons,
                        actions: _isReady ? _menu.actionsWith(const []) : const [],
                        isReady: _isReady,
                      ),
              if (_isCovered)
                Padding(
                  padding: EdgeInsets.only(bottom: _live.isOn ? LiveControls.heightIn(Room.of(context)) : 0),
                  child: _buildCover(state, queue),
                ),
              // Clicks on the words are for the picture behind them.
              if (_isReady && !_isCovered && !_isScrubbing)
                IgnorePointer(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Observe(
                        _playback.subtitle,
                        builder: (context, text) =>
                            SubtitleView(text: text, preferences: _session.preferences, insets: _subtitleInsets),
                      ),
                      ObserveAll(
                        [_playback.subtitlePictures, _services.preferences.pictureShape],
                        builder: (context) => PgsView(
                          cue: _playback.subtitlePictures.value,
                          source: state.source,
                          shape: _services.preferences.pictureShape.value,
                          insets: _subtitleInsets,
                        ),
                      ),
                      ObserveAll(
                        [
                          _playback.styledSubtitles,
                          _playback.position,
                          _playback.subtitleOffset,
                          _services.preferences.pictureShape,
                        ],
                        builder: (context) => switch (_playback.styledSubtitles.value) {
                          null => const SizedBox.shrink(),
                          final StyledSubtitles subtitles => StyledView(
                            subtitles: subtitles,
                            clock: _playback.clock,
                            offset: _playback.subtitleOffset.value,
                            source: state.source,
                            shape: _services.preferences.pictureShape.value,
                            insets: _subtitleInsets,
                          ),
                        },
                      ),
                    ],
                  ),
                ),
              if (_isOfferShown)
                Positioned(
                  left: Room.sidesOf(context).left,
                  right: Room.sidesOf(context).right,
                  bottom: _offerInset,
                  child: OfferView(
                    offer: offer!,
                    focusNode: _offer,
                    onAccept: () => unawaited(_player.acceptOffer()),
                    onDismiss: _player.dismissOffer,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget? _buildCover(PlaybackState state, QueuePlayerState queue) {
    if (queue.failure case final Exception error) {
      return Cover(child: ErrorPanel.of(error, onRetry: () => unawaited(_player.unpause())));
    }

    if (state.phase == PlaybackPhase.failed) {
      return Cover(
        child: ErrorPanel(
          message: _describe(state.problem),
          onRetry: () => unawaited(_player.unpause()),
          isOdd: state.problem == PlaybackProblem.unplayable,
          otherActions: [
            if (state.problem == PlaybackProblem.unplayable && _player.deliveries.isNotEmpty)
              RowAction(label: t('play_another_way'), onSelect: () => unawaited(_openMenu(_menu.chooseDelivery))),
          ],
        ),
      );
    }

    final next = _next;
    return next == null || queue.phase != QueuePhase.upNext
        ? null
        : Cover(
            child: UpNext(next: next, state: queue, onPlay: () => unawaited(_player.next())),
          );
  }

  bool _isWaiting(PlaybackState state) {
    final isLoading = state.phase == PlaybackPhase.loading || state.phase == PlaybackPhase.stopped;
    return !_isCovered && (isLoading || state.isStalled);
  }

  String _describe(PlaybackProblem? problem) => switch (problem) {
    PlaybackProblem.serverUnreachable => t('error_server_unreachable'),
    PlaybackProblem.notAllowed => t('player_error_not_allowed'),
    PlaybackProblem.noPlayer => t('player_error_missing', {'app': appName}),
    _ => _live.isOn ? t('player_error_channel') : t('player_error_unplayable'),
  };
}

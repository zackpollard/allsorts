import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/button_row.dart';
import '../components/edges.dart';
import '../components/hand_button.dart';
import '../components/load_view.dart';
import '../components/observe.dart';
import '../components/panel.dart';
import '../components/room.dart';
import '../components/sheet.dart';
import '../components/spinner.dart';
import '../components/toasts.dart';
import '../components/volume.dart';
import '../components/way_back.dart';
import '../constants.dart';
import '../format.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/hands.dart';
import '../input/remote.dart';
import '../input/tab_stops.dart';
import '../input/wheel.dart';
import '../platform/platform.dart';
import '../scope.dart';
import '../theme.dart';
import 'live_tv/live_controls.dart';
import 'live_tv/live_remote.dart';
import 'live_tv/on_channel.dart';
import 'player/below_lists.dart';
import 'player/cover.dart';
import 'player/hand_buttons.dart';
import 'player/hand_controls.dart';
import 'player/offer_view.dart';
import 'player/playback_info.dart';
import 'player/player_menu.dart';
import 'player/screen_hold.dart';
import 'player/seek_bubble.dart';
import 'player/small_picture.dart';
import 'player/subtitle_wait.dart';
import 'player/video_clicks.dart';
import 'player/video_hand.dart';
import 'player/video_lock.dart';
import 'player/video_stage.dart';
import 'player/video_subtitles.dart';
import 'player_controls.dart';
import 'remote/device_panel.dart';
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
  late final Setting<bool> _isInfoShown = _session.preferences.isInfoShown;
  late final Hands? _hands = _services.hands;
  late final bool _hasVolume = _services.platform.hasVolume;
  late final Scrubber _scrubber = Scrubber(player: _player, profile: _session.profile);
  late final PlayerMenu _menu = PlayerMenu(
    session: _session,
    findCapabilities: () => _services.platform.capabilities,
    open: (menu) => unawaited(_openMenu(menu)),
    onPanelGone: () => setState(() => _hasPanel = false),
    say: _say,
    toggleInfo: () => setState(() => _isInfoShown.value = !_isInfoShown.value),
    hasInfo: () => _isInfoShown.value,
  );

  late final LiveRemote _live = LiveRemote(
    session: _session,
    open: (menu) => unawaited(_openMenu(menu)),
    showControls: () => _showControls(_isReady ? _resting : _screen),
    goToControls: () => _goTo(_isReady ? _firstStop : _screen),
  );

  /// Of a picture that fills a narrow page.
  static const _seenOverSheet = 0.4;

  /// How much along the edges of the screen a pull is for the system.
  static const _systemSides = 24.0;
  static const _systemEnds = 48.0;

  /// Beside what is offered on a picture that does not fill the page.
  static const _offerMargin = 12.0;

  /// Has focus while there is nothing on the screen but the video.
  final _screen = FocusNode();
  final _timeline = FocusNode();
  final _buttons = FocusNode();
  final _offer = FocusNode();
  final _list = FocusNode();
  late final ScreenHold _hold = ScreenHold(_services.platform.screenCare);

  /// Null where the device has no such window.
  late final SmallPicture? _small = switch (_services.platform.smallWindow) {
    final SmallWindow window => SmallPicture(window, isAutomatic: _services.preferences.isGoingSmall),
    null => null,
  };

  /// How everything lay when it was last built.
  late VideoStage _stage;

  /// The form for which the keys have found their place.
  ControlsForm? _settledForm;

  /// What sheets over this leave in sight. Their contexts begin at [_inside].
  final _inSight = ValueNotifier(0.0);
  final _inside = GlobalKey();

  /// Whether the picture has all of a page that has room for more, because someone asked for that.
  bool _isFilled = false;

  /// Whether nothing on the screen may be pressed until someone unlocks it.
  bool _isLocked = false;
  final _lock = GlobalKey<VideoLockState>();
  late final List<void Function()> _stops;
  late final StreamSubscription<PlaybackNotice> _notices;
  Timer? _hide;
  Timer? _offerEnd;
  Timer? _dimming;

  /// Runs while a tap has only just brought the controls. The next one may still be for the video behind them.
  Timer? _arrival;
  bool _hasControls = true;
  bool _isDim = false;
  bool _hasPanel = false;

  /// One menu can lead to another, which then takes its place.
  int _menus = 0;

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
      _isReady &&
      !_isSmall &&
      !_isElsewhere &&
      !_isCovered &&
      !_isLocked &&
      !_isScrubbing &&
      (_player.offer.value != null || _isLiveOffered) &&
      (_hasControls || !_isOfferOld);

  /// Whoever is behind a broadcast gets the way back to it where it has no place beside the line.
  bool get _isLiveOffered => !_stage.isBar && _playback.isBehind;

  /// Whether there are controls to go to. Below the picture they stay.
  bool get _areControlsOut => _hasControls || _stage.isBelow;

  /// How much of the picture they take at its foot.
  double get _controlsHeight => switch (_stage.form) {
    _ when !_hasControls => 0,
    ControlsForm.bar => _live.isOn ? LiveControls.height : PlayerControls.height,
    ControlsForm.over => HandControls.footIn(context),
    ControlsForm.below => 0,
  };

  double get _offerInset => switch (_stage.form) {
    ControlsForm.below => _offerMargin,
    _ when _hasControls => _controlsHeight,
    _ => Room.sidesOf(context, bottom: Room.of(context).margin).bottom,
  };

  /// Above whatever else is at the bottom, and beside a menu. A button to skip fits beside the subtitles, except in a
  /// window that is narrower than a TV.
  EdgeInsets get _subtitleInsets {
    if (_isSmall) {
      return EdgeInsets.zero;
    }

    final isNarrow = _services.platform.isNear && MediaQuery.sizeOf(context).width < Sizes.canvas.width;
    final offerHeight = switch (_player.offer.value) {
      _ when !_isOfferShown => 0.0,
      _ when !_stage.isBar => WhiteOffer.height,
      SkipOffer() => isNarrow ? OfferView.skipHeight : 0.0,
      _ => OfferView.cardHeight,
    };
    final hasSheet = _hasPanel && _stage.form == ControlsForm.over && Room.of(context).isNarrow;
    final bottom = switch (offerHeight) {
      _ when hasSheet => _stage.picture.height - _headOfSheets,
      > 0 => _offerInset + offerHeight,
      _ => _controlsHeight,
    };
    // Unlike this screen, menus follow the language.
    return EdgeInsetsDirectional.only(
      bottom: bottom,
      end: _hasPanel ? panelWidthIn(context) : 0,
    ).resolve(reading.value.language.isRightToLeft ? TextDirection.rtl : TextDirection.ltr);
  }

  /// Where the remote is while the controls show, unless someone moves on.
  FocusNode get _firstStop => _player.canSeek ? _timeline : _buttons;

  bool get _isAmongControls =>
      _list.hasFocus ||
      _timeline.hasFocus ||
      _buttons.hasFocus && !_isPointed ||
      _hasControls && _offer.hasFocus && _isOfferChosen;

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
    return !hasOverlay && !_isScrubbing;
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
      if (_services.platform.screenCare case final ScreenCare care) care.canTurn.listen((_) => _refresh()),
      if (_small case final SmallPicture small) small.isOn.listen((_) => _onSmall()),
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
    _hold.giveBack();
    _small?.close();
    _inSight.dispose();
    for (final timer in [_hide, _offerEnd, _dimming, _arrival]) {
      timer?.cancel();
    }
    for (final node in [_screen, _timeline, _buttons, _offer, _list]) {
      node.dispose();
    }
    super.dispose();
  }

  void _refresh() {
    if (_isCovered && !_wasCovered) {
      _closeMenus();
      // That has to be answered.
      _isLocked = false;
    }
    _wasCovered = _isCovered;
    _small?.follow(_goesOnOutside ? _shape : null);
    setState(() {});
    _settleFocus();
  }

  /// Whoever chose something else to watch wants to see it, wherever they did that: on a page over the video, or on
  /// a phone. And tracks and chapters on a menu are those of the last video.
  void _followWatched() {
    final id = _findWatchedId();
    if (id != _watchedId) {
      _watchedId = id;
      // A place in the last one is none in this.
      _scrubber.cancel();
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

  /// Whether this page is in the small window.
  bool get _isSmall => _small?.holdsPage ?? false;

  /// Whether the picture is in there without this page.
  bool get _isElsewhere => _small?.isElsewhere ?? false;

  /// Whoever goes to another app while a video plays, or is about to, takes it along.
  bool get _goesOnOutside =>
      !_isCovered && (_phase == PlaybackPhase.playing || _phase == PlaybackPhase.loading) && _isReady;

  /// How wide the picture is for its height, as far as anybody knows.
  double get _shape => _playback.state.value.source?.aspectRatio ?? 16 / 9;

  /// The window has no room for more than the picture. Menus have gone when someone comes back, and all else is as it was.
  void _onSmall() {
    if (_isSmall) {
      _closeMenus();
    }
    _refresh();
  }

  Future<void> _goSmall() async {
    if (!await _small!.enter(_shape)) {
      _say(t('small_window_refused', {'app': appName}));
    }
  }

  void _onPlayback(PlaybackState state) {
    // Paused from elsewhere, or by leaving the app, which takes the picture away as well.
    _hasControls = _hasControls || state.phase == PlaybackPhase.paused;
    _isDim = _isDim && state.phase == PlaybackPhase.playing;
    _refresh();
    if (state.phase == PlaybackPhase.playing) {
      _hideSoon();
      if (!_isDim) {
        _dimSoon();
      }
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
      _renewOffer(isPassing: offer is SkipOffer || offer == null && _isLiveOffered);
    }
    _refresh();
  }

  /// One that [isPassing] is only in sight for a while. After that it comes with the controls.
  void _renewOffer({required bool isPassing}) {
    _offerEnd?.cancel();
    _isOfferOld = false;
    if (isPassing) {
      _offerEnd = Timer(offerTimeout, _ageOffer);
    }
  }

  void _ageOffer() {
    _isOfferOld = true;
    _refresh();
  }

  /// The way back to live comes and goes with the distance to it.
  void _followBroadcast() {
    if (_playback.isBehind != _wasBehind) {
      _wasBehind = _playback.isBehind;
      if (_player.offer.value == null && _isLiveOffered) {
        _renewOffer(isPassing: true);
      }
      _refresh();
    }
  }

  void _onScrub(Duration? target) {
    final isScrubbing = target != null;
    // The line shows where a pull on the picture leads. Taps have a sign for that.
    final hasControls = _hasControls || _scrubber.isHeld && _stage.form == ControlsForm.over;
    if (isScrubbing != _isScrubbing || hasControls != _hasControls) {
      _isScrubbing = isScrubbing;
      _hasControls = hasControls;
      _refresh();
      _hideSoon();
    }
  }

  void _onNotice(PlaybackNotice notice) => _say(switch (notice) {
    PlaybackNotice.deliveryChanged => t('player_notice_delivery'),
    PlaybackNotice.qualityLowered => t('player_notice_quality'),
    PlaybackNotice.codecTooSlow => t('player_notice_codec', {
      'codec': formatCodec(_playback.state.value.custom?.codec ?? ''),
    }),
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
    _dimSoon();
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
    _dimSoon();
  }

  /// Whether nobody is busy with the controls. Who has them read aloud cannot tell that they went, so they stay.
  bool get _isLeftAlone =>
      _phase == PlaybackPhase.playing &&
      !_isScrubbing &&
      (ModalRoute.of(context)?.isCurrent ?? false) &&
      (_stage.isBar || !MediaQuery.accessibleNavigationOf(context));

  void _hideSoon() {
    _hide?.cancel();
    _hide = Timer(controlsTimeout, () {
      if (_hasControls && _isLeftAlone) {
        _hideControls();
      }
    });
  }

  /// What stays below the picture shines less once nobody has touched anything for a while.
  void _dimSoon() {
    _dimming?.cancel();
    if (_isDim) {
      setState(() => _isDim = false);
    }
    _dimming = Timer(dimTimeout, () {
      if (_stage.isBelow && _isLeftAlone) {
        setState(() => _isDim = true);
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
    if (!_refuse() && _isReady && !_isCovered) {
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

    final hasButtons = _areControlsOut && _isReady;
    final places = [
      if (_isOfferShown) _offer,
      if (hasButtons) ...[_firstStop, _buttons, if (_stage.isBelow) _list],
      if (!_isOfferShown && (_hasVolume || !hasButtons)) _screen,
    ];
    if (!places.any((place) => place.hasPrimaryFocus)) {
      (hasButtons ? _resting : places.first).requestFocus();
    }
  });

  Future<void> _openMenu(Future<void> Function(BuildContext context) menu) async {
    _menus++;
    setState(() => _hasPanel = true);
    try {
      await menu(_inside.currentContext!);
    } finally {
      _menus--;
      if (mounted) {
        _hasPanel = _hasPanel && _menus > 0;
        _hideSoon();
        _dimSoon();
        _refresh();
      }
    }
  }

  void _setLock({required bool isOn}) {
    _isLocked = isOn;
    isOn ? _hideControls() : _showControls(_besideControls);
  }

  /// Whether it is locked. Then whoever tried something is told how that ends.
  bool _refuse() {
    if (_isLocked) {
      _lock.currentState?.explain();
    }
    return _isLocked;
  }

  void _onNumber(String number) => _refuse() ? null : _live.onNumber(number);

  void _onBack() {
    if (_refuse()) {
      return;
    }

    if (_isScrubbing) {
      _scrubber.cancel();
    } else if (_isWhole) {
      _leaveFilledScreen();
    } else if (_hasControls && _phase == PlaybackPhase.playing) {
      _hideControls();
    } else if (_isOfferShown && !_hasControls) {
      _player.offer.value == null ? _ageOffer() : _player.dismissOffer();
    }
  }

  bool _onPress(RemotePress press) {
    if (_refuse()) {
      // How loud it is remains up to the keys, as on the device itself.
      return !press.key.isLoudness;
    }

    final isBeside = _hasVolume && !_isAmongControls;
    if (isBeside && !_isCovered && (press.key == RemoteKey.up || press.key == RemoteKey.down)) {
      turnVolume(_services, _player, steps: press.key == RemoteKey.up ? 1 : -1);
      return true;
    }

    final isAtTop = press.key == RemoteKey.up && _timeline.hasFocus;
    if (_live.onPress(press, isBare: isBeside || !_areControlsOut || !_isReady || _isCovered || isAtTop)) {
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
      case RemoteKey.down when _stage.isBelow && _buttons.hasFocus && !_isPointed:
        _list.requestFocus();
      case RemoteKey.up when _list.hasFocus:
        _goTo(_buttons);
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
      case final key when key.isLoudness:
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

  /// A click on the picture itself. The controls came with the mouse already.
  void _onClick() {
    if (_isReady && !_isCovered) {
      _select(_hasVolume ? _besideControls : _firstStop);
    }
  }

  /// With a finger there is nothing before the tap, so that shows and hides them.
  void _onTap() {
    if (_hasControls) {
      _hideControls();
      return;
    }

    _arrival?.cancel();
    _arrival = Timer(kDoubleTapTimeout, _refresh);
    _showControls(_besideControls);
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

  /// The arrows of a tablet and of a small window ask for all of the page, and a phone is turned.
  void _fillScreen() {
    if (_services.platform.fullScreen case final FullScreen fullScreen) {
      fullScreen.toggle();
    } else if (_hold.canTurn) {
      setState(() => _hold.turn(isLying: true));
    } else {
      setState(() => _isFilled = true);
    }
  }

  /// Whether a button brought the picture to the whole screen. Then there is a page to go back to, with all of the rest.
  bool get _isWhole => _isFilled || _hold.isLaid;

  void _leaveFilledScreen() {
    if (_isFilled) {
      setState(() => _isFilled = false);
    } else {
      setState(() => _hold.turn(isLying: false));
    }
  }

  VideoStage _findStage(BuildContext context) {
    final platform = _services.platform;
    return !platform.isNear
        ? VideoStage.whole(context)
        : VideoStage.of(
            context,
            // The controls stay where they are from channel to channel.
            aspect: _live.isOn ? null : _playback.state.value.source?.aspectRatio,
            isFilled: _isFilled || _isSmall || (platform.fullScreen?.isOn.value ?? false),
            isTouched: platform.fullScreen == null && platform.atHand.value.touch,
          );
  }

  /// What the system has along the edges stands on the picture where that fills the page. A page over the video wants it
  /// back.
  void _followStage() {
    if (_settledForm != _stage.form) {
      _settledForm = _stage.form;
      if (_stage.isBelow) {
        _hold.isLaid = false;
      }
      _settleFocus();
    }
    final hasPicture = TickerMode.valuesOf(context).enabled;
    final isWhole = _stage.form == ControlsForm.over;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        // In the small window they are those of another app.
        if (!_isSmall) {
          _hold.showBars(isOn: !hasPicture || !isWhole);
        }
        _inSight.value = _headOfSheets;
      }
    });
  }

  /// Where a sheet begins at the highest: below the picture, or where that fills the page, below much of it.
  double get _headOfSheets => switch (_stage.form) {
    ControlsForm.below => _stage.picture.bottom,
    ControlsForm.over => _stage.picture.height * _seenOverSheet,
    ControlsForm.bar => 0,
  };

  @override
  Widget build(BuildContext context) {
    final state = _playback.state.value;
    final queue = _player.state.value;
    final stage = _stage = _findStage(context);
    _followStage();
    return BackForKeys(
      isKept: !_canLeave,
      isBegun: _isScrubbing || _isLocked || _isWhole,
      onBack: _onBack,
      child: InSight(
        height: _inSight,
        child: RemoteArea(
          key: _inside,
          focusNode: _screen,
          isAutofocused: true,
          takesLetters: true,
          onPress: _onPress,
          onTab: _onTab,
          onNumber: _live.isOn ? _onNumber : null,
          canBeginWithDash: !_hasVolume,
          child: WheelSteps(
            onStep: _hasVolume ? (direction) => turnVolume(_services, _player, steps: -direction) : null,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (stage.isBelow) CustomPaint(painter: _GroundPainter(around: stage.picture)),
                // Nothing may be painted under this: the video is behind the app.
                Positioned.fromRect(
                  key: const ValueKey('picture'),
                  rect: stage.picture,
                  child: _services.platform.buildVideo(context),
                ),
                if (_isSmall) _buildSmall(state) else ..._buildFront(state, queue),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Everything before the picture.
  List<Widget> _buildFront(PlaybackState state, QueuePlayerState queue) {
    final stage = _stage;
    // Whoever is on a channel that fails still has the others.
    final hasHandControls = !stage.isBar && (!_isCovered || _live.isOn) && (!_isElsewhere || stage.isBelow);
    final cover = _isCovered
        ? _buildCover(state, queue)
        : _isElsewhere
        ? Cover(
            child: PictureElsewhere(
              hasSubtitles: _playback.state.value.subtitleStream != null,
              onReturn: _small!.leave,
            ),
          )
        : null;
    return [
      _onPicture([
        if (_hands != null) _buildHand(),
        if (_isWaiting(state) && !_isElsewhere) const _Waiting(),
        if (_isInfoShown.value && _isReady && !_isCovered && !stage.isBelow)
          PlaybackInfo(playback: _playback, hasControls: _hasControls, head: stage.isBar ? 0 : HandControls.headHeight)
        else
          GroupBadge(
            group: _session.syncPlay.group,
            hasControls: _hasControls,
            top: stage.isBar ? GroupBadge.usualTop : HandControls.headHeight,
          ),
      ]),
      if (_isCovered) const Positioned.fill(child: ColoredBox(color: Palette.scrim)),
      if (_isElsewhere) _onPicture(const [ColoredBox(color: Palette.black)]),
      // Whoever goes from channel to channel has to see which one it was that failed.
      if (queue.item case final BaseItemDto item when stage.isBar && (_isCovered ? _live.isOn : _hasControls))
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
      if (hasHandControls)
        _buildHandControls(queue.item, cover: cover)
      else if (cover != null)
        Positioned.fill(
          child: Padding(
            padding: EdgeInsets.only(bottom: stage.isBar && _live.isOn ? LiveControls.heightIn(Room.of(context)) : 0),
            child: cover,
          ),
        ),
      if (Hands.near(context) case final Hands hands when !hasHandControls) _buildArrow(hands),
      _onPicture([
        if (_isReady && !_isCovered && !_isElsewhere && !_isScrubbing) ...[_buildSubtitles(), _buildSubtitleWait()],
        if (_isOfferShown)
          Positioned(
            left: stage.isBelow ? _offerMargin : Room.sidesOf(context).left,
            right: stage.isBelow ? _offerMargin : Room.sidesOf(context).right,
            bottom: _offerInset,
            child: _buildOffer(_player.offer.value),
          ),
      ]),
      if (_isLocked) VideoLock(key: _lock, onUnlock: () => _setLock(isOn: false)),
    ];
  }

  /// Presses on the words are for the picture behind them.
  Widget _buildSubtitles() => IgnorePointer(
    child: VideoSubtitles(playback: _playback, insets: _subtitleInsets, isSmallerWithPicture: !_stage.isBar),
  );

  Widget _buildSubtitleWait() => Observe(
    _playback.subtitleWait,
    builder: (context, since) => since == null
        ? const SizedBox.shrink()
        : SubtitleWait(
            measure: () => _playback.subtitlesWaited,
            insets: _subtitleInsets,
            hasControls: _areControlsOut,
            canDrawIn: _menu.canDrawInSubtitles,
          ),
  );

  /// All that has room in the [SmallWindow].
  Widget _buildSmall(PlaybackState state) => _onPicture([
    if (_isWaiting(state)) const _Waiting(),
    if (_isReady && !_isCovered) _buildSubtitles(),
    if (_queuePhase == QueuePhase.failed || state.phase == PlaybackPhase.failed)
      const Center(child: Icon(AppIcons.error, size: 40, color: Palette.text)),
  ]);

  Widget _buildHand() {
    final page = MediaQuery.sizeOf(context);
    final picture = _stage.picture;
    final isOver = _stage.form == ControlsForm.over;
    // Held upright a hand pulls the picture up and down for other reasons, such as to get to what is below it.
    final hasLevels = isOver && picture.width > picture.height && _services.preferences.hasLevelPulls.value;
    final volume = _services.platform.screenCare?.volume;
    return VideoHand(
      player: _player,
      scrubber: _scrubber,
      isReady: _isReady && !_isCovered,
      hasControls: _hasControls,
      onTap: _onTap,
      brightness: hasLevels ? _hold.brightness : null,
      loudness: hasLevels && volume != null ? (get: volume.get, set: (level) => unawaited(volume.set(level))) : null,
      edges: EdgeInsets.fromLTRB(
        _systemSides,
        max(0, _systemEnds - picture.top),
        _systemSides,
        max(0, _systemEnds - (page.height - picture.bottom)),
      ),
      bubble: isOver ? null : _buildBubble,
      child: VideoClicks(onPress: _onClick, onEnter: _leavePointed),
    );
  }

  Widget _buildBubble(Duration place, {required bool isLive}) {
    Widget bubble({ProgrammeTimes? programme}) =>
        SeekBubble(player: _player, place: place, isLive: isLive, programme: programme, isForFingers: true);
    return _live.isOn
        ? OnChannel(
            scrubber: _scrubber,
            builder: (_, moment) => bubble(programme: moment.times),
          )
        : bubble();
  }

  /// What belongs to the picture goes by the room that has, and not by that of the page.
  Widget _onPicture(List<Widget> children) {
    final stack = Stack(fit: StackFit.expand, children: children);
    return Positioned.fromRect(
      rect: _stage.picture,
      child: _stage.isBelow
          ? MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(size: _stage.picture.size, padding: EdgeInsets.zero, viewPadding: EdgeInsets.zero),
              child: stack,
            )
          : stack,
    );
  }

  /// Without one of the player it is the way back to live.
  Widget _buildOffer(Offer? offer) {
    void accept() => unawaited(_player.acceptOffer());
    return offer != null && _stage.isBar
        ? OfferView(offer: offer, focusNode: _offer, onAccept: accept, onDismiss: _player.dismissOffer)
        : Align(
            alignment: Alignment.centerRight,
            heightFactor: 1,
            child: offer == null
                ? WhiteOffer(
                    icon: AppIcons.liveTv,
                    label: t('go_to_live'),
                    focusNode: _offer,
                    onAccept: () => unawaited(_player.catchUp()),
                  )
                : WhiteOffer.of(offer, focusNode: _offer, onAccept: accept, onDismiss: _player.dismissOffer),
          );
  }

  /// The way back comes and goes with the controls, and with the pointer of a mouse.
  Widget _buildArrow(Hands hands) {
    final (:start, :top) = BackArrow.placeIn(context);
    final edges = WithinEdges.of(context);
    return Positioned(
      top: top + edges.top,
      left: start + edges.start,
      child: Observe(
        hands.inUse,
        builder: (context, hand) => hand == Hand.mouse || hand == Hand.finger && (_hasControls || _isCovered)
            ? const BackArrow()
            : const SizedBox.shrink(),
      ),
    );
  }

  Widget _buildHandControls(BaseItemDto? item, {Widget? cover}) {
    if (!_live.isOn) {
      return _handControls(
        cover: cover,
        caption: item == null ? const VideoCaption(title: '') : VideoCaption.of(item),
        actions: _menu.actionsForFingers(isBelow: _stage.isBelow),
        before: _toolOf(AppIcons.previous, t('previous'), _player.queue.state.value.before, _player.previous),
        after: _toolOf(AppIcons.next, t('next'), _next, _player.next),
        list: QueueBelow(player: _player, focusNode: _list, onMenu: (menu) => unawaited(_openMenu(menu))),
      );
    }

    return OnChannel(
      scrubber: _scrubber,
      builder: (context, moment) {
        final ChannelMoment(:programme, :times, :time) = moment;
        final (special, lesser) = _live.actionsForFingers(programme);
        return _handControls(
          cover: cover,
          caption: VideoCaption.on(moment, _session.liveTv.settings),
          actions: _menu.actionsForFingers(special: special, lesser: lesser, isBelow: _stage.isBelow),
          before: HandTool(
            icon: AppIcons.arrowDown,
            label: t('channel_down'),
            onPress: () => unawaited(_session.watch.step(-1)),
          ),
          after: HandTool(
            icon: AppIcons.arrowUp,
            label: t('channel_up'),
            onPress: () => unawaited(_session.watch.step(1)),
          ),
          programme: times,
          line: programme == null ? null : ProgrammeLine(programme: programme, time: time),
          list: OnNowBelow(focusNode: _list, onMenu: (menu) => unawaited(_openMenu(menu))),
        );
      },
    );
  }

  /// Greyed out where there is nothing on that side. Without anything on both it is not there.
  HandTool? _toolOf(IconData icon, String label, Object? target, Future<void> Function() go) =>
      _player.queue.state.value.entries.length < 2
      ? null
      : HandTool(icon: icon, label: label, onPress: target == null ? null : () => unawaited(go()));

  Widget _handControls({
    required Widget? cover,
    required VideoCaption caption,
    required List<RowAction> actions,
    required HandTool? before,
    required HandTool? after,
    required Widget list,
    ProgrammeTimes? programme,
    Widget? line,
  }) {
    final platform = _services.platform;
    return ObserveAll(
      [if (_hasVolume) _playback.volume, ?platform.fullScreen?.isOn, _services.preferences.pictureShape],
      builder: (context) => HandControls(
        stage: _stage,
        isShown: _isCovered || _hasControls && !(_stage.isBelow && _scrubber.isHeld),
        isArriving: _arrival?.isActive ?? false,
        isDim: _isDim,
        cover: cover,
        caption: caption,
        player: _player,
        scrubber: _scrubber,
        timelineNode: _timeline,
        buttonsNode: _buttons,
        actions: actions,
        tools: _findTools(),
        lowerTools: _findLowerTools(),
        isReady: _isReady && !_isCovered,
        programme: programme,
        line: line,
        before: before,
        after: after,
        info: _isInfoShown.value && _isReady ? PlaybackInfo.within(playback: _playback) : null,
        list: list,
      ),
    );
  }

  List<HandTool> _findTools() => [
    if (_hasVolume)
      HandTool(
        icon: volumeIcon(_playback.volume.value),
        label: t(_playback.volume.value.isMuted ? 'unmute' : 'mute'),
        onPress: _player.toggleMute,
      ),
    HandTool(icon: AppIcons.cast, label: t('play_on'), onPress: () => unawaited(_openMenu(openDevices))),
    if (_small != null && _services.platform.car?.state.value.isInCar != true)
      HandTool(
        icon: AppIcons.smallWindow,
        label: t('small_window'),
        onPress: _isReady ? () => unawaited(_goSmall()) : null,
      ),
    if (_stage.isBelow)
      HandTool(icon: AppIcons.fullScreen, label: t('full_screen'), onPress: _fillScreen)
    else
      HandTool(icon: AppIcons.lockOpen, label: t('lock_controls'), onPress: () => _setLock(isOn: true)),
  ];

  List<HandTool> _findLowerTools() {
    final shape = _services.preferences.pictureShape.value;
    final isLying = _stage.picture.width > _stage.picture.height;
    return [
      if (_services.platform.capabilities.pictureShapes.contains(PictureShape.zoom))
        HandTool(
          icon: AppIcons.fitScreen,
          label: t(shape == PictureShape.zoom ? 'picture_fit' : 'picture_zoom'),
          onPress: () => _player.setPictureShape(shape == PictureShape.zoom ? PictureShape.fit : PictureShape.zoom),
        ),
      if (_isFilled)
        HandTool(icon: AppIcons.leaveFullScreen, label: t('full_screen_leave'), onPress: _leaveFilledScreen)
      else if (_hold.canTurn)
        isLying
            ? HandTool(icon: AppIcons.turnScreen, label: t('turn_back'), onPress: _leaveFilledScreen)
            : HandTool(icon: AppIcons.fullScreen, label: t('full_screen'), onPress: _fillScreen),
    ];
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

/// Presses go to the picture behind it.
class _Waiting extends StatelessWidget {
  const _Waiting();

  @override
  Widget build(BuildContext context) => const IgnorePointer(child: Center(child: Spinner(size: 64)));
}

/// Everything beside a picture that does not fill the page.
class _GroundPainter extends CustomPainter {
  const _GroundPainter({required this.around});

  final Rect around;

  @override
  void paint(Canvas canvas, Size size) {
    final ground = Paint()..color = Palette.background;
    canvas
      ..drawRect(Rect.fromLTRB(0, 0, size.width, around.top), ground)
      ..drawRect(Rect.fromLTRB(0, around.bottom, size.width, size.height), ground);
  }

  @override
  bool shouldRepaint(_GroundPainter old) => old.around != around;
}

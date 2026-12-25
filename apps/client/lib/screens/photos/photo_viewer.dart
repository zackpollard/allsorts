import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../app.dart';
import '../../components/artwork_image.dart';
import '../../components/button_row.dart';
import '../../components/load_view.dart';
import '../../components/option_menu.dart';
import '../../components/page_change.dart';
import '../../components/page_clicks.dart';
import '../../components/page_hand.dart';
import '../../components/page_turner.dart';
import '../../components/picture_keeper.dart';
import '../../components/sight_listener.dart';
import '../../components/spinner.dart';
import '../../components/stay_awake.dart';
import '../../components/way_back.dart';
import '../../components/zoom_hint.dart';
import '../../constants.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/front_screen.dart';
import '../../input/hands.dart';
import '../../input/remote.dart';
import '../../input/tab_stops.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../player/screen_hold.dart';
import 'photo_controls.dart';
import 'photo_info.dart';
import 'photo_loader.dart';
import 'photo_page.dart';

/// Shows pictures one after another over the whole screen, by hand or as a slideshow.
///
/// [first] is on screen at once, while [load] finds the others. [onMove] says how far from the first one
/// someone has gone, in the order of the list.
Future<void> openPhotos(
  BuildContext context, {
  required Future<PhotoReel> Function() load,
  BaseItemDto? first,
  bool isRunning = false,
  ValueChanged<int>? onMove,
}) =>
    Navigator.of(context).push(photoRoute(PhotoViewer(load: load, first: first, isRunning: isRunning, onMove: onMove)));

/// Fills the screen, and a finger pulls it down again. The way back is only there with everything else that lies over a
/// picture, so the viewer has it.
Route<void> photoRoute(PhotoViewer viewer) => screenRoute(viewer, hasCorner: false, hasArrow: false, way: PageWay.over);

class PhotoViewer extends StatefulWidget {
  const PhotoViewer({super.key, required this.load, this.first, this.isRunning = false, this.onMove});

  final Future<PhotoReel> Function() load;
  final BaseItemDto? first;
  final bool isRunning;
  final ValueChanged<int>? onMove;

  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

/// What lies over the picture.
enum _Overlay { none, caption, buttons }

class _PhotoViewerState extends State<PhotoViewer> {
  /// How long a picture that cannot be shown holds up a slideshow.
  static const _brokenTime = Duration(seconds: 1);

  /// Pictures one press passes, by how long the key has been held.
  static const _strides = [1, 3, 10, 30];

  late final Session _session = SessionScope.of(context);
  late final Photos _photos = _session.photos;
  late final Logger _logger = ServicesScope.of(context).logger;
  late final _loader = PhotoLoader(_session.client, pictureAt: (uri) => pictureAt(context, uri, isKept: false));
  late final List<void Function()> _stops;
  late final SightListener _sight;
  final _screen = FocusNode();
  final _buttons = FocusNode();
  final _tryAgain = FocusNode();

  /// Marked here since the list was loaded.
  final _favorites = <String, bool>{};

  /// Null until it is known where among the others the first picture is.
  PhotoReel? _reel;
  int _firstIndex = 0;
  bool _isFinding = false;
  Exception? _failure;

  /// Why the picture on screen could not be loaded.
  PictureProblem? _problem;

  /// The slideshow cannot go on from here for now.
  bool _isHeldUp = false;

  int _direction = 1;
  PictureZoom? _zoom;
  bool _isZoomHeld = false;
  late _Overlay _overlay = _isInHand ? _Overlay.none : _Overlay.caption;
  late final _hold = ScreenHold(ServicesScope.of(context).platform.screenCare);
  late bool _isRunning = widget.isRunning;

  /// The slideshow goes on once the video is over.
  bool _isVideoPartOfShow = false;

  /// Videos in a row that could not be played.
  int _failedVideos = 0;

  /// Pictures pass by faster than they load, so only their number is shown.
  bool _isRushing = false;
  int _held = 0;
  Timer? _hide;
  Timer? _next;
  Timer? _again;
  Timer? _rest;

  /// Every change of picture takes a new number. Work that finds its number is old gives up.
  int _attempt = 0;

  BaseItemDto? get _item => _reel == null ? widget.first : _reel!.current;

  bool get _isVideo => _item?.type == BaseItemKind.video;

  bool get _canPlay => _isVideo && _session.profile.canPlayMedia;

  /// A slideshow does not send its videos to another device or a group. There it shows just their picture.
  bool get _isShownVideo => _canPlay && _session.player.director == null;

  /// With fingers there is nothing over a picture until one of them asks for it.
  bool get _isInHand => Hands.canTouch(context);

  /// No menu or video is over it, and the app is in view.
  bool get _isInFront {
    final state = WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed;
    return state == AppLifecycleState.resumed && (ModalRoute.of(context)?.isCurrent ?? false);
  }

  @override
  void initState() {
    super.initState();
    final player = _session.player;
    _stops = [player.state.listen((_) => _onPlayer()), player.playback.state.listen((_) => _onPlayer())];
    _sight = SightListener(ServicesScope.of(context).platform, onShow: () => _loader.renew(context));
    if (_overlay != _Overlay.none) {
      _hideSoon();
    }
    unawaited(_find());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final screen = MediaQuery.sizeOf(context);
    _zoom = _zoom?.turned(screenWidth: screen.width, screenHeight: screen.height);
    // A video of a slideshow plays, or has just ended, and to arrive there would start it again.
    final isPlaying = _isRunning && _isShownVideo;
    if (_isInHand && _loader.fit(_measureScreen()) && _reel != null && !isPlaying) {
      unawaited(_arrive());
    }
  }

  PhotoBox _measureScreen() {
    final Size(:width, :height) = View.of(context).physicalSize;
    return (width: width.round(), height: height.round());
  }

  @override
  void dispose() {
    _attempt++;
    _hold.giveBack();
    for (final stop in _stops) {
      stop();
    }
    _sight.dispose();
    _hide?.cancel();
    _next?.cancel();
    _again?.cancel();
    _rest?.cancel();
    _screen.dispose();
    _buttons.dispose();
    _tryAgain.dispose();
    _loader.dispose();
    super.dispose();
  }

  /// Finds the pictures around the first one.
  Future<void> _find() async {
    if (_isFinding) {
      return;
    }

    _isFinding = true;
    if (widget.first case final BaseItemDto first) {
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? unawaited(_loadFirst(first)) : null);
    }
    try {
      final reel = await widget.load();
      if (!mounted) {
        return;
      }

      setState(() => _reel = reel);
      _firstIndex = reel.index;
      await _arrive();
    } on Exception catch (error, stack) {
      _logger.error('Could not find the pictures', error, stack);
      if (mounted) {
        _fail(error);
      }
    } finally {
      _isFinding = false;
    }
  }

  Future<void> _loadFirst(BaseItemDto first) async {
    final problem = await _loader.load(context, first);
    if (mounted && _reel == null) {
      setState(() => _problem = problem);
    }
  }

  /// Loads the picture at the new place, then the ones beside it.
  Future<void> _arrive() async {
    final attempt = ++_attempt;
    final reel = _reel!;
    _next?.cancel();
    _again?.cancel();
    await reel.ensure();
    if (attempt != _attempt) {
      return;
    }

    final item = reel.current;
    if (item == null) {
      _fail(reel.items.failure);
      return;
    }

    _endFailure();
    widget.onMove?.call(reel.index - _firstIndex);
    if (_isRunning && _isShownVideo) {
      _play(isPartOfShow: true);
      return;
    }

    final problem = await _loader.load(context, item);
    if (attempt != _attempt || !mounted) {
      return;
    }

    _failedVideos = 0;
    setState(() {
      _problem = problem;
      _isHeldUp = problem != null;
    });
    if (problem == PictureProblem.serverAway) {
      _tryLater();
      return;
    }

    _advanceSoon(isBroken: problem != null);
    await reel.ensureBeside();
    if (attempt != _attempt || !mounted) {
      return;
    }

    final beside = [?reel.at(reel.position.value + 1), ?reel.at(reel.position.value - 1)];
    _loader.keepOnly([item, ...beside]);
    for (final other in beside) {
      unawaited(_loader.load(context, other));
    }
  }

  /// Without a picture to look at, the remote goes to the button that tries again.
  void _fail(Exception? failure) {
    if (failure == null) {
      return _endFailure();
    }

    setState(() {
      _failure = failure;
      _isHeldUp = true;
    });
    if (_item == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _tryAgain.requestFocus() : null);
    }
    if (failure is ServerUnreachable) {
      _tryLater();
    }
  }

  void _endFailure() {
    if (_tryAgain.hasFocus) {
      _screen.requestFocus();
    }
    setState(() => _failure = null);
  }

  void _tryLater() {
    _again?.cancel();
    _again = Timer(retryDelay, () => unawaited(_reel == null ? _find() : _arrive()));
  }

  void _advanceSoon({bool isBroken = false}) {
    _next?.cancel();
    if (_isRunning && !_isVideoPartOfShow) {
      final time = isBroken ? _brokenTime : Duration(seconds: _photos.preferences.slideSeconds.value);
      _next = Timer(time, () => unawaited(_advance()));
    }
  }

  /// Waits while nobody can see it, and for a slow picture rather than show an empty screen.
  Future<void> _advance() async {
    final reel = _reel;
    if (reel == null || !_isInFront) {
      return _advanceSoon();
    }

    final attempt = _attempt;
    final next = await reel.getNext();
    final problem = next == null || !mounted ? null : await _loader.load(context, next);
    if (attempt != _attempt || !mounted || !_isRunning) {
      return;
    }

    final isServerAway = next == null ? reel.items.failure is ServerUnreachable : problem == PictureProblem.serverAway;
    if (isServerAway) {
      setState(() => _isHeldUp = true);
      _next = Timer(retryDelay, () => unawaited(_advance()));
      return;
    }

    reel.advance();
    _change(direction: 1);
  }

  void _move(int direction, RemotePress press) {
    final reel = _reel;
    if (reel == null) {
      // Finding the others failed, so this is a good moment to try again.
      unawaited(_find());
      return;
    }

    _held = press.isRepeat ? _held + 1 : 0;
    final stride = _strides[(_held ~/ repeatsPerStride).clamp(0, _strides.length - 1)];
    final before = reel.position.value;
    reel.move(direction * stride);
    if (reel.position.value == before) {
      // The first or last one. Saying which one it is tells why nothing happens.
      _showCaption();
    } else if (press.isRepeat) {
      _rush();
    } else {
      _change(direction: direction);
    }
  }

  void _change({required int direction}) {
    _rest?.cancel();
    setState(() {
      _direction = direction;
      _isRushing = false;
      _zoom = null;
      _problem = null;
    });
    unawaited(_arrive());
  }

  /// Loads nothing until the key is let go.
  void _rush() {
    _attempt++;
    _next?.cancel();
    _again?.cancel();
    setState(() {
      _isRushing = true;
      _zoom = null;
      _problem = null;
    });
    _showCaption();
    _rest?.cancel();
    _rest = Timer(restDelay, () {
      setState(() => _isRushing = false);
      unawaited(_arrive());
    });
  }

  void _showCaption() {
    if (_isInHand) {
      return;
    }

    if (_overlay == _Overlay.none) {
      setState(() => _overlay = _Overlay.caption);
    }
    _hideSoon();
  }

  void _showButtons() {
    setState(() => _overlay = _Overlay.buttons);
    // A finger takes them away as it brought them.
    if (!Hands.areFingers(context) || _isRunning) {
      _hideSoon();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _buttons.requestFocus());
  }

  void _hideOverlay() {
    _hide?.cancel();
    setState(() => _overlay = _Overlay.none);
    // Else it may be on the button that tries again.
    if (_buttons.hasFocus) {
      _screen.requestFocus();
    }
  }

  void _hideSoon() {
    _hide?.cancel();
    _hide = Timer(controlsTimeout, () => _isInFront ? _hideOverlay() : _hideSoon());
  }

  void _setRunning({required bool isRunning}) {
    setState(() {
      _isRunning = isRunning;
      _zoom = null;
    });
    if (!isRunning) {
      _next?.cancel();
      _showCaption();
      return;
    }

    _hideOverlay();
    _isShownVideo ? _play(isPartOfShow: true) : _advanceSoon();
  }

  /// In place: the video comes up over the picture and gives way to it again.
  void _play({bool isPartOfShow = false}) {
    final item = _item!;
    _next?.cancel();
    _isVideoPartOfShow = isPartOfShow;
    final Session(:player) = _session;
    final from = isPartOfShow ? Duration.zero : player.getResumePoint(item, item.resumePosition);
    unawaited(player.play(item, from: from));
  }

  void _onPlayer() {
    if (!_isVideoPartOfShow) {
      return;
    }

    final player = _session.player.state.value;
    final playback = _session.player.playback.state.value;
    switch (player.phase) {
      case QueuePhase.idle:
        _isVideoPartOfShow = false;
        _failedVideos = 0;
        // Whoever leaves a video in the middle wants to do something else.
        playback.phase == PlaybackPhase.ended ? unawaited(_advance()) : _setRunning(isRunning: false);
      // The player itself waits for a server that is away.
      case QueuePhase.failed when player.failure is! ServerUnreachable:
      case QueuePhase.open
          when playback.phase == PlaybackPhase.failed && playback.problem != PlaybackProblem.serverUnreachable:
        _passOverVideo();
      case _:
    }
  }

  /// Like any other picture that cannot be shown, unless there is nothing but such videos.
  void _passOverVideo() {
    _isVideoPartOfShow = false;
    // Not at once, because the player is still telling others about it.
    scheduleMicrotask(() => unawaited(_session.player.stop()));
    if (++_failedVideos < _reel!.total) {
      _advanceSoon(isBroken: true);
    } else {
      _setRunning(isRunning: false);
    }
  }

  void _zoomCloser() {
    final item = _item;
    final size = item == null ? null : _loader.getSize(item);
    if (_isVideo || _isRushing || size == null) {
      return;
    }

    _next?.cancel();
    setState(() {
      _isRunning = false;
      _overlay = _Overlay.caption;
      _zoom = (_zoom ?? _newZoom(size)).closer();
    });
    _screen.requestFocus();
    _hideSoon();
    if (!_zoom!.isClose) {
      _zoomOut();
    }
  }

  PictureZoom _newZoom(Size picture) {
    final screen = MediaQuery.sizeOf(context);
    return PictureZoom(
      pictureWidth: picture.width,
      pictureHeight: picture.height,
      screenWidth: screen.width,
      screenHeight: screen.height,
    );
  }

  void _zoomOut() {
    setState(() => _zoom = _zoom?.reset());
    _loader.dropCloser(_item!);
  }

  /// What fingers can make larger. Null for a video, and while the picture is not there.
  PictureZoom? get _zoomInHand {
    final item = _item;
    final size = item == null || _isVideo || _isRushing ? null : _loader.getSize(item);
    return size == null ? null : _zoom ?? _newZoom(size);
  }

  void _onZoom(PictureZoom zoom, {required bool isHeld}) {
    _next?.cancel();
    setState(() {
      _isRunning = false;
      _zoom = zoom;
      _isZoomHeld = isHeld;
    });
    if (!zoom.isClose && !isHeld) {
      _loader.dropCloser(_item!);
    }
  }

  /// The mark of a video plays it. Everything else on a picture only shows what there is to do, or takes that away.
  void _onTap(Offset place) {
    if (FrontScreen.notePress(context, at: _placeOnScreen(place), isTyping: false) || _item == null) {
      return;
    }

    final isOnMark = (place - context.size!.center(Offset.zero)).distance <= PlayMark.reach;
    if (_canPlay && isOnMark) {
      return _play();
    }

    _overlay == _Overlay.buttons ? _hideOverlay() : _showButtons();
  }

  Offset _placeOnScreen(Offset place) => (context.findRenderObject()! as RenderBox).localToGlobal(place);

  Future<void> _toggleFavorite() async {
    final item = _item!;
    final isFavorite = !_isFavorite(item);
    setState(() => _favorites[item.id!] = isFavorite);
    try {
      await _session.library.setFavorite(item.id!, isFavorite: isFavorite);
    } on Exception catch (error, stack) {
      _logger.error('Could not mark the picture', error, stack);
      if (mounted) {
        setState(() => _favorites[item.id!] = !isFavorite);
      }
    }
  }

  bool _isFavorite(BaseItemDto item) => _favorites[item.id] ?? item.isFavorite;

  /// The picture on screen stays, only the ones around it change.
  void _toggleShuffle() {
    final reel = _reel!;
    setState(() => reel.isShuffled ? reel.unshuffle() : reel.shuffle());
    unawaited(_arrive());
  }

  Future<void> _chooseTime() async {
    final setting = _photos.preferences.slideSeconds;
    final choice = await showOptions(
      context,
      title: t('slideshow_time'),
      selected: setting.value,
      options: [
        for (final seconds in PhotoPreferences.slideChoices) Option(value: seconds, label: plural('seconds', seconds)),
      ],
    );
    if (choice != null && mounted) {
      setState(() => setting.value = choice.value);
      _advanceSoon();
    }
  }

  List<RowAction> _actions(BaseItemDto item) => [
    if (_canPlay) RowAction(label: t('play'), icon: AppIcons.play, onSelect: _play),
    if ((_reel?.total ?? 0) > 1)
      RowAction(
        label: t(_isRunning ? 'pause' : 'slideshow'),
        icon: _isRunning ? AppIcons.pause : AppIcons.slideshow,
        onSelect: () => _setRunning(isRunning: !_isRunning),
      ),
    // Fingers do that by themselves.
    if (!_isVideo && !_isInHand) RowAction(label: t('zoom'), icon: AppIcons.zoomIn, onSelect: _zoomCloser),
    RowAction(
      label: t('favorite'),
      icon: _isFavorite(item) ? AppIcons.favorite : AppIcons.favoriteBorder,
      isOn: _isFavorite(item),
      onSelect: () => unawaited(_toggleFavorite()),
    ),
    if ((_reel?.total ?? 0) > 2)
      RowAction(
        label: '${t('shuffle')}: ${t(_reel!.isShuffled ? 'on' : 'off')}',
        icon: AppIcons.shuffle,
        isOn: _reel!.isShuffled,
        onSelect: _toggleShuffle,
      ),
    RowAction(
      label: plural('seconds', _photos.preferences.slideSeconds.value),
      icon: AppIcons.timer,
      onSelect: () => unawaited(_chooseTime()),
    ),
    RowAction(label: t('details'), icon: AppIcons.info, onSelect: () => unawaited(showPhotoInfo(context, item))),
  ];

  bool _onPress(RemotePress press) {
    final isForMusic = press.key.isMedia && _session.music.song.value != null;
    if (isForMusic || (_failure != null && _item == null)) {
      return false;
    }

    if (_zoom?.isClose ?? false) {
      return _onClosePress(press);
    }

    switch (press.key) {
      case RemoteKey.left || RemoteKey.previous || RemoteKey.rewind:
        _move(-1, press);
      case RemoteKey.right || RemoteKey.next || RemoteKey.forward:
        _move(1, press);
      case RemoteKey.up when _overlay == _Overlay.buttons:
        _hideOverlay();
      case RemoteKey.select when _canPlay && !press.isRepeat:
        _play();
      case RemoteKey.up || RemoteKey.down || RemoteKey.select when _item != null:
        _showButtons();
      case RemoteKey.playPause when !press.isRepeat:
        _setRunning(isRunning: !_isRunning);
      case RemoteKey.play when !_isRunning:
        _setRunning(isRunning: true);
      case RemoteKey.pause || RemoteKey.stop when _isRunning:
        _setRunning(isRunning: false);
      case _:
        break;
    }
    return true;
  }

  /// The buttons are all there is to stop at.
  bool _onTab(TabPress press) {
    if (_overlay == _Overlay.buttons) {
      enterTabStop(_buttons, press);
    } else if (_item != null && !(_zoom?.isClose ?? false)) {
      _showButtons();
    }
    return true;
  }

  void _onClick(RemotePress press) =>
      _overlay == _Overlay.buttons && press.key == RemoteKey.select ? _hideOverlay() : _onPress(press);

  bool _onClosePress(RemotePress press) {
    setState(
      () => _zoom = switch (press.key) {
        RemoteKey.left => _zoom!.move(right: -1),
        RemoteKey.right => _zoom!.move(right: 1),
        RemoteKey.up => _zoom!.move(down: -1),
        RemoteKey.down => _zoom!.move(down: 1),
        _ => _zoom,
      },
    );
    if (press.key == RemoteKey.select && !press.isRepeat) {
      _zoomCloser();
    }
    return true;
  }

  /// Back first ends what was begun here, then leaves.
  void _onBack() => (_zoom?.isClose ?? false) ? _zoomOut() : _hideOverlay();

  @override
  Widget build(BuildContext context) {
    final item = _item;
    final isClose = _zoom?.isClose ?? false;
    _hold.showBars(isOn: _overlay == _Overlay.buttons || item == null);
    return StayAwake(
      isActive: _isRunning && !_isHeldUp && (_reel?.total ?? 0) > 1,
      child: BackForKeys(
        isKept: _overlay == _Overlay.buttons,
        isBegun: isClose,
        onBack: _onBack,
        child: RemoteArea(
          focusNode: _screen,
          isAutofocused: true,
          takesLetters: true,
          onPress: _onPress,
          onTab: _onTab,
          onHold: _zoomCloser,
          child: ColoredBox(
            color: photoBackground,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (item != null)
                  PageClicks(
                    onPress: _onClick,
                    onTurn: _turnBy,
                    onHold: _isInHand ? null : _zoomCloser,
                    isBusy: _overlay == _Overlay.buttons,
                    child: _isInHand ? _buildInHand(item) : _buildPages(item),
                  ),
                if (item == null && _failure != null)
                  ErrorPanel.of(_failure!, focusNode: _tryAgain, onRetry: _retry)
                else if (_reel != null && _reel!.items.total == 0)
                  Center(child: Text(t('library_empty'), style: TextStyles.heading))
                else if (item == null && !_isRushing)
                  const Center(child: Spinner(size: 64)),
                if (isClose && !_isInHand)
                  const ZoomHint()
                else if (item != null && _overlay != _Overlay.none || _isRushing)
                  PhotoControls(
                    item: item,
                    position: _reel?.position.value,
                    total: _reel?.total ?? 0,
                    focusNode: _buttons,
                    onPress: _hideSoon,
                    actions: item != null && _overlay == _Overlay.buttons ? _actions(item) : null,
                  ),
                PassingArrow(isNeeded: _overlay == _Overlay.buttons || item == null),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _turnBy(int direction) => _move(direction, const RemotePress(RemoteKey.right, isRepeat: false));

  Widget _buildPages(BaseItemDto item) => PageTurner(
    direction: _direction,
    textDirection: Directionality.of(context),
    isAnimated: !_isRushing,
    child: _buildPage(item),
  );

  Widget _buildInHand(BaseItemDto item) => PageHand(
    id: item.id!,
    direction: _direction,
    textDirection: Directionality.of(context),
    isAnimated: !_isRushing,
    zoom: _zoomInHand,
    onZoom: _onZoom,
    onTurn: (direction) async => _turnBy(direction),
    onTap: _onTap,
    pageAt: (step) => step == 0 ? _buildPage(item) : _buildBeside(step),
  );

  Widget _buildPage(BaseItemDto item) => PhotoPage(
    key: ValueKey(item.id),
    item: item,
    loader: _loader,
    zoom: _zoom,
    isHeld: _isZoomHeld,
    problem: _problem,
    isRushing: _isRushing,
  );

  /// The picture before or after this one, for a finger that pulls it in.
  Widget? _buildBeside(int step) {
    final reel = _reel;
    final place = (reel?.position.value ?? 0) + step;
    if (reel == null || place < 0 || place >= reel.total) {
      return null;
    }

    return switch (reel.at(place)) {
      final BaseItemDto item => PhotoPage(key: ValueKey(item.id), item: item, loader: _loader),
      null => Center(key: ValueKey(place), child: const Spinner(size: 64)),
    };
  }

  void _retry() {
    _endFailure();
    unawaited(_reel == null ? _find() : _arrive());
  }
}

import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../app.dart';
import '../../components/button_row.dart';
import '../../components/load_view.dart';
import '../../components/option_menu.dart';
import '../../components/spinner.dart';
import '../../constants.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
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
}) => Navigator.of(
  context,
).push(screenRoute(PhotoViewer(load: load, first: first, isRunning: isRunning, onMove: onMove)));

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

class _PhotoViewerState extends State<PhotoViewer> with SingleTickerProviderStateMixin {
  /// How long a picture that cannot be shown holds up a slideshow.
  static const _brokenTime = Duration(seconds: 1);

  /// Pictures one press passes, by how long the key has been held.
  static const _strides = [1, 3, 10, 30];

  late final Session _session = SessionScope.of(context);
  late final Photos _photos = _session.photos;
  late final Logger _logger = ServicesScope.of(context).logger;
  late final _loader = PhotoLoader(_session.client);
  late final _slide = AnimationController(vsync: this, duration: scrollDuration, value: 1);
  late final void Function() _stopPlayer;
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

  /// The picture that slides out.
  BaseItemDto? _leaving;
  int _direction = 1;
  PictureZoom? _zoom;
  _Overlay _overlay = _Overlay.caption;
  late bool _isRunning = widget.isRunning;

  /// The slideshow goes on once the video is over.
  bool _isVideoPartOfShow = false;

  /// Pictures pass by faster than they load, so only their number is shown.
  bool _isRushing = false;
  int _held = 0;
  Timer? _hide;
  Timer? _next;
  Timer? _rest;

  /// Every change of picture takes a new number. Work that finds its number is old gives up.
  int _attempt = 0;

  BaseItemDto? get _item => _reel == null ? widget.first : _reel!.current;

  bool get _isVideo => _item?.type == BaseItemKind.video;

  /// No menu or video is over it, and the app is in view.
  bool get _isInFront {
    final state = WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed;
    return state == AppLifecycleState.resumed && (ModalRoute.of(context)?.isCurrent ?? false);
  }

  @override
  void initState() {
    super.initState();
    _stopPlayer = _session.player.state.listen(_onPlayer);
    _slide.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        setState(() => _leaving = null);
      }
    });
    _hideSoon();
    unawaited(_find());
  }

  @override
  void dispose() {
    _attempt++;
    _stopPlayer();
    _hide?.cancel();
    _next?.cancel();
    _rest?.cancel();
    _slide.dispose();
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
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? unawaited(_loader.load(context, first)) : null);
    }
    try {
      final reel = await widget.load();
      if (!mounted) {
        return;
      }

      setState(() {
        _reel = reel;
        _failure = null;
      });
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

  /// Loads the picture at the new place, then the ones beside it.
  Future<void> _arrive() async {
    final attempt = ++_attempt;
    final reel = _reel!;
    _next?.cancel();
    await reel.ensure();
    if (attempt != _attempt) {
      return;
    }

    final item = reel.current;
    setState(() => _failure = null);
    if (item == null) {
      _fail(reel.items.failure);
      return;
    }

    widget.onMove?.call(reel.index - _firstIndex);
    if (_isRunning && _isVideo) {
      _play(isPartOfShow: true);
      return;
    }

    final isLoaded = await _loader.load(context, item);
    if (attempt != _attempt || !mounted) {
      return;
    }

    _advanceSoon(isBroken: !isLoaded);
    final beside = [?reel.at(reel.position.value + 1), ?reel.at(reel.position.value - 1)];
    _loader.keepOnly([item, ...beside]);
    for (final other in beside) {
      unawaited(_loader.load(context, other));
    }
  }

  /// Without a picture to look at, the remote goes to the button that tries again.
  void _fail(Exception? failure) {
    setState(() => _failure = failure);
    if (failure != null && _item == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _tryAgain.requestFocus());
    }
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
    if (reel.at(reel.position.value + 1) case final BaseItemDto next) {
      await _loader.load(context, next);
    }
    if (attempt != _attempt || !mounted || !_isRunning) {
      return;
    }

    final leaving = _item;
    reel.advance();
    _change(leaving, direction: 1);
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
    final leaving = _item;
    final before = reel.position.value;
    reel.move(direction * stride);
    if (reel.position.value == before) {
      // The first or last one. Saying which one it is tells why nothing happens.
      _showCaption();
    } else if (press.isRepeat) {
      _rush();
    } else {
      _change(leaving, direction: direction);
    }
  }

  void _change(BaseItemDto? leaving, {required int direction}) {
    _rest?.cancel();
    setState(() {
      _leaving = leaving?.id == _item?.id ? null : leaving;
      _direction = direction;
      _isRushing = false;
      _zoom = null;
    });
    unawaited(_slide.forward(from: 0));
    unawaited(_arrive());
  }

  /// Loads nothing until the key is let go.
  void _rush() {
    _attempt++;
    _next?.cancel();
    _slide.value = 1;
    setState(() {
      _leaving = null;
      _isRushing = true;
      _zoom = null;
    });
    _showCaption();
    _rest?.cancel();
    _rest = Timer(restDelay, () {
      setState(() => _isRushing = false);
      unawaited(_arrive());
    });
  }

  void _showCaption() {
    if (_overlay == _Overlay.none) {
      setState(() => _overlay = _Overlay.caption);
    }
    _hideSoon();
  }

  void _showButtons() {
    setState(() => _overlay = _Overlay.buttons);
    _hideSoon();
    WidgetsBinding.instance.addPostFrameCallback((_) => _buttons.requestFocus());
  }

  void _hideOverlay() {
    _hide?.cancel();
    setState(() => _overlay = _Overlay.none);
    _screen.requestFocus();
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
    _isVideo ? _play(isPartOfShow: true) : _advanceSoon();
  }

  /// In place: the video comes up over the picture and gives way to it again.
  void _play({bool isPartOfShow = false}) {
    final item = _item!;
    _next?.cancel();
    _isVideoPartOfShow = isPartOfShow;
    unawaited(_session.player.play(item, from: isPartOfShow ? Duration.zero : item.resumePosition));
  }

  void _onPlayer(QueuePlayerState state) {
    if (state.phase != QueuePhase.idle || !_isVideoPartOfShow) {
      return;
    }

    _isVideoPartOfShow = false;
    // Whoever leaves a video in the middle wants to do something else.
    final isOver = _session.player.playback.state.value.phase == PlaybackPhase.ended;
    if (isOver) {
      unawaited(_advance());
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
    if (_isVideo) RowAction(label: t('play'), icon: AppIcons.play, onSelect: _play),
    if ((_reel?.total ?? 0) > 1)
      RowAction(
        label: t(_isRunning ? 'pause' : 'slideshow'),
        icon: _isRunning ? AppIcons.pause : AppIcons.slideshow,
        onSelect: () => _setRunning(isRunning: !_isRunning),
      ),
    if (!_isVideo) RowAction(label: t('zoom'), icon: AppIcons.zoomIn, onSelect: _zoomCloser),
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
    if (_failure != null && _item == null) {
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
      case RemoteKey.select when _isVideo && !press.isRepeat:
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

  /// The new picture pushes the old one out.
  Animation<Offset> _slideFor(BaseItemDto shown) {
    final aside = Offset(_direction.toDouble(), 0);
    final way = shown.id == _item?.id ? Tween(begin: aside, end: Offset.zero) : Tween(begin: Offset.zero, end: -aside);
    return _slide.drive(way.chain(CurveTween(curve: Curves.easeOutCubic)));
  }

  @override
  Widget build(BuildContext context) {
    final item = _item;
    final isClose = _zoom?.isClose ?? false;
    return PopScope(
      canPop: _overlay != _Overlay.buttons && !isClose,
      onPopInvokedWithResult: (didPop, _) => didPop ? null : _onBack(),
      child: RemoteArea(
        focusNode: _screen,
        isAutofocused: true,
        onPress: _onPress,
        onHold: _zoomCloser,
        child: ColoredBox(
          color: photoBackground,
          child: Stack(
            fit: StackFit.expand,
            children: [
              for (final shown in [?_leaving, ?item])
                SlideTransition(
                  key: ValueKey(shown.id),
                  position: _slideFor(shown),
                  child: PhotoPage(
                    item: shown,
                    loader: _loader,
                    zoom: shown.id == item?.id ? _zoom : null,
                    isRushing: _isRushing,
                  ),
                ),
              if (item == null && _failure != null)
                ErrorPanel(message: describeError(_failure!), focusNode: _tryAgain, onRetry: _retry)
              else if (_reel != null && _reel!.items.total == 0)
                Center(child: Text(t('library_empty'), style: TextStyles.heading))
              else if (item == null && !_isRushing)
                const Center(child: Spinner(size: 64)),
              if (isClose && _overlay != _Overlay.none)
                const PhotoHint()
              else if (item != null && _overlay != _Overlay.none || _isRushing)
                PhotoControls(
                  item: item,
                  position: _reel?.position.value,
                  total: _reel?.total ?? 0,
                  focusNode: _buttons,
                  onPress: _hideSoon,
                  actions: item != null && _overlay == _Overlay.buttons ? _actions(item) : null,
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _retry() {
    setState(() => _failure = null);
    _screen.requestFocus();
    if (_reel == null) {
      unawaited(_find());
      return;
    }

    unawaited(_reel!.retry().then((_) => mounted ? _arrive() : null));
  }
}

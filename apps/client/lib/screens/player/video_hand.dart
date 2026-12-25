import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../components/item_card.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/front_screen.dart';
import '../../input/hands.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'hand_buttons.dart';

/// What fingers do on the picture of a video, all in one place because each of them has to know of the others:
///
/// - a tap shows the controls or hides them,
/// - two taps go back at the left and on at the right, and every further one adds to that. In the middle they pause,
/// - a pull to the side looks for a place nearby,
/// - a pull up or down makes the picture brighter at the left, and the sound louder at the right,
/// - holding plays at double speed,
/// - two fingers make the picture fill the screen, or fit it.
///
/// What begins at the edge of the screen is for the system. All of this has a button as well, or can be switched off.
class VideoHand extends StatefulWidget {
  const VideoHand({
    super.key,
    required this.player,
    required this.scrubber,
    required this.isReady,
    required this.hasControls,
    required this.onTap,
    this.brightness,
    this.loudness,
    this.edges = EdgeInsets.zero,
    this.bubble,
    required this.child,
  });

  final QueuePlayer player;
  final Scrubber scrubber;

  /// Whether there is anything to do but to show the controls.
  final bool isReady;
  final bool hasControls;

  /// Shows the controls, or hides them.
  final VoidCallback onTap;

  /// What a pull up or down is for at the left and at the right. Null where it does nothing.
  final HandLevel? brightness;
  final HandLevel? loudness;

  /// Where pulls are for the system.
  final EdgeInsets edges;

  /// Shows the place that a pull has led to, where no line does.
  final Widget Function(Duration place, {required bool isLive})? bubble;

  /// What the mouse does here.
  final Widget child;

  @override
  State<VideoHand> createState() => _VideoHandState();
}

/// Something that a pull makes more or less, from 0 to 1.
typedef HandLevel = ({Future<double> Function() get, ValueChanged<double> set});

/// The parts of the picture, from left to right.
enum _Side { left, middle, right }

enum _Pull { none, place, level, shape }

class _VideoHandState extends State<VideoHand> {
  /// A pull all across the picture goes as far as this.
  static const _reach = Duration(seconds: 90);

  /// So near to where it began that a pull means nothing.
  static const _backReach = 10.0;

  /// Two fingers this much further apart, or closer together, mean it.
  static const _pinch = 1.15;

  /// Of the height of the picture, from nothing to everything.
  static const _levelReach = 0.8;

  /// After the first two, others may take a little longer.
  static const _moreTaps = Duration(milliseconds: 700);
  static const _signDuration = Duration(milliseconds: 800);
  static const _fast = 2.0;

  /// Where signs stand that belong to one side of the picture.
  static const _aside = 0.7;

  final _sign = ValueNotifier<Widget?>(null);
  Alignment _signPlace = Alignment.center;
  Timer? _signEnd;

  /// Everything that touches the picture, and where the first of them came down.
  final _fingers = <int>{};
  Offset _down = Offset.zero;

  /// Something was done with these fingers already. Until all of them are gone nothing else begins.
  bool _isSpent = false;
  _Pull _pull = _Pull.none;
  Offset _begin = Offset.zero;

  /// Where the video was, or where taps have led to if it has not gone there yet.
  Aim _from = (place: Duration.zero, isLive: false);
  bool _hasSkipped = false;
  bool _isBack = false;
  bool _isForLight = false;

  /// Where that was. Null until the device has said it.
  double? _level;

  /// Runs while another tap belongs to the ones before.
  Timer? _taps;
  Timer? _hiding;
  int _count = 0;
  _Side _side = _Side.middle;
  bool _hasShown = false;

  /// Before it was made faster.
  double? _usualSpeed;
  late final void Function() _stop;

  Playback get _playback => widget.player.playback;

  bool get _isPlaying => _playback.state.value.phase == PlaybackPhase.playing;

  Size get _size => context.size!;

  @override
  void initState() {
    super.initState();
    _stop = widget.scrubber.target.listen(_onTarget);
  }

  @override
  void dispose() {
    _stop();
    for (final timer in [_signEnd, _taps, _hiding]) {
      timer?.cancel();
    }
    _sign.dispose();
    // The page is being built, and hears of both.
    scheduleMicrotask(_letGo);
    super.dispose();
  }

  /// Ends what a finger was doing when this went, such as with the small window.
  void _letGo() {
    if (_usualSpeed case final double speed) {
      unawaited(widget.player.setSpeed(speed));
    }
    if (_pull == _Pull.place) {
      widget.scrubber.cancel();
    }
  }

  void _show(Widget sign, {Alignment at = Alignment.center, bool isLasting = false}) {
    _signPlace = at;
    _sign.value = sign;
    _signEnd?.cancel();
    _signEnd = isLasting ? null : Timer(_signDuration, _clearSign);
  }

  void _clearSign() => _sign.value = null;

  void _onDown(PointerDownEvent event) {
    if (!fingers.contains(event.kind)) {
      return;
    }

    if (_fingers.isEmpty) {
      _down = event.localPosition;
      // It can also be the second half of the double tap that started the video.
      _isSpent = FrontScreen.notePress(context, at: event.position, isTyping: false);
    } else if (_pull == _Pull.place) {
      _isSpent = true;
      _endPull(isMeant: false);
    }
    _fingers.add(event.pointer);
  }

  void _onUp(PointerEvent event) {
    _fingers.remove(event.pointer);
  }

  // Taps.

  _Side _sideOf(Offset place) => _Side.values[(place.dx / _size.width * 3).floor().clamp(0, 2)];

  void _onTap(TapUpDetails tap) {
    if (_isSpent) {
      return;
    }

    final side = _sideOf(tap.localPosition);
    if (widget.isReady && (_taps?.isActive ?? false) && side == _side) {
      _count++;
      _onMoreTaps(side);
      return;
    }

    _side = side;
    _count = 1;
    _hasShown = !widget.hasControls;
    _hiding?.cancel();
    if (widget.hasControls && widget.isReady) {
      // They may still be wanted for a second tap, which is for the video.
      _hiding = Timer(kDoubleTapTimeout, widget.onTap);
    } else {
      widget.onTap();
    }
    _taps = Timer(kDoubleTapTimeout, () {});
  }

  void _onMoreTaps(_Side side) {
    if (_count == 2) {
      _hiding?.cancel();
      if (_hasShown) {
        widget.onTap();
      }
    }
    if (side == _Side.middle) {
      _taps?.cancel();
      _show(HandSign(icon: _isPlaying ? AppIcons.pause : AppIcons.play));
      unawaited(widget.player.togglePause());
      return;
    }

    _taps?.cancel();
    _taps = Timer(_moreTaps, () {});
    if (widget.player.canSeek) {
      _skip(isForward: side == _Side.right);
    }
  }

  void _skip({required bool isForward}) {
    final profile = SessionScope.of(context).profile;
    final length = isForward ? profile.skipForwardLength : profile.skipBackLength;
    widget.scrubber.move(isForward ? 1 : -1);
    _show(
      _Ground(
        child: SkipSign(length: length * (_count - 1), isForward: isForward, size: 52),
      ),
      at: Alignment(isForward ? _aside : -_aside, 0),
    );
  }

  // Holding.

  void _speedUp() {
    final speeds = ServicesScope.of(context).platform.capabilities.speeds;
    if (_isSpent || !widget.isReady || !_isPlaying || !widget.player.canSetSpeed || !speeds.contains(_fast)) {
      return;
    }

    unawaited(Feedback.forLongPress(context));
    _usualSpeed = _playback.state.value.speed;
    unawaited(widget.player.setSpeed(_fast));
    _show(
      HandSign(icon: AppIcons.forward, text: describeSpeed(_fast)),
      at: const Alignment(0, -_aside),
      isLasting: true,
    );
  }

  void _slowDown() {
    if (_usualSpeed case final double speed) {
      _usualSpeed = null;
      unawaited(widget.player.setSpeed(speed));
      _signEnd?.cancel();
      _signEnd = Timer(Duration.zero, _clearSign);
    }
  }

  // Pulls.

  bool get _isAtEdge => !widget.edges.deflateRect(Offset.zero & _size).contains(_down);

  HandLevel? get _pulled => _isForLight ? widget.brightness : widget.loudness;

  /// The mark can go from under the finger, such as with the next video, in which the place would be another one.
  void _onTarget(Duration? target) {
    if (target == null && _pull == _Pull.place) {
      _endPull(isMeant: false);
    }
  }

  void _startPull(ScaleStartDetails start) {
    if (_isSpent || !widget.isReady || _isAtEdge) {
      return;
    }

    if (_fingers.length > 1) {
      _pull = _Pull.shape;
      return;
    }

    final moved = start.localFocalPoint - _down;
    _begin = start.localFocalPoint;
    if (moved.dx.abs() >= moved.dy.abs()) {
      if (widget.player.canSeek) {
        final skipped = widget.scrubber.target.value;
        _hasSkipped = skipped != null;
        _from = skipped == null
            ? (place: _playback.position.value, isLive: _playback.isAtLive)
            : (place: skipped, isLive: widget.scrubber.isAtLive);
        _pull = _Pull.place;
        _isBack = true;
        _lookAt(0);
      }
    } else {
      _isForLight = _down.dx < _size.width / 2;
      if (_pulled case final HandLevel pulled) {
        _pull = _Pull.level;
        _level = null;
        unawaited(pulled.get().then((level) => _level = level));
      }
    }
  }

  void _goOn(ScaleUpdateDetails update) {
    final by = update.localFocalPoint - _begin;
    switch (_pull) {
      case _Pull.place:
        _lookAt(by.dx);
      case _Pull.level:
        _setLevel(-by.dy / (_size.height * _levelReach));
      case _Pull.shape when update.scale > _pinch || update.scale < 1 / _pinch:
        _endPull(isMeant: true);
        _setShape(update.scale > 1 ? PictureShape.zoom : PictureShape.fit);
      case _:
        break;
    }
  }

  void _lookAt(double by) {
    final isBack = by.abs() < _backReach;
    if (isBack && !_isBack) {
      unawaited(HapticFeedback.selectionClick());
    }
    _isBack = isBack;
    final aim = widget.scrubber.aim(_from.place + _reach * (by / _size.width), reach: Duration.zero);
    widget.scrubber.hold(_isBack ? _from : aim);
    if (widget.bubble case final bubble?) {
      final place = widget.scrubber.target.value ?? _from.place;
      _show(bubble(place, isLive: widget.scrubber.isAtLive), isLasting: true);
    }
  }

  void _setLevel(double by) {
    final from = _level;
    if (from == null) {
      return;
    }

    final level = (from + by).clamp(0.0, 1.0);
    _pulled?.set(level);
    _show(
      HandSign(
        icon: _isForLight ? AppIcons.brightness : (level == 0 ? AppIcons.muted : AppIcons.volume),
        text: t('percent', {'number': (level * 100).round()}),
        level: level,
      ),
      at: Alignment(_isForLight ? -_aside : _aside, 0),
    );
  }

  void _setShape(PictureShape shape) {
    if (!ServicesScope.of(context).platform.capabilities.pictureShapes.contains(shape)) {
      return;
    }

    widget.player.setPictureShape(shape);
    _show(HandSign(icon: AppIcons.fitScreen, text: t(shape == PictureShape.zoom ? 'picture_zoom' : 'picture_fit')));
  }

  void _endPull({required bool isMeant}) {
    final pull = _pull;
    _pull = _Pull.none;
    if (pull == _Pull.none) {
      return;
    }

    _isSpent = true;
    if (pull == _Pull.place) {
      _letPlaceGo(isMeant: isMeant && !_isBack);
      if (widget.bubble != null) {
        _clearSign();
      }
    }
  }

  /// Where taps have led to stays, whatever comes of the pull after them.
  void _letPlaceGo({required bool isMeant}) {
    final scrubber = widget.scrubber;
    if (_hasSkipped && !isMeant && scrubber.isHeld) {
      scrubber.hold(_from);
    }
    isMeant || _hasSkipped ? scrubber.confirm() : scrubber.cancel();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _onDown,
    onPointerUp: _onUp,
    onPointerCancel: (event) {
      _onUp(event);
      _endPull(isMeant: false);
    },
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      supportedDevices: fingers,
      onTapUp: _onTap,
      onLongPress: _speedUp,
      onLongPressUp: _slowDown,
      onLongPressCancel: _slowDown,
      onScaleStart: _startPull,
      onScaleUpdate: _goOn,
      onScaleEnd: (_) => _endPull(isMeant: true),
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          IgnorePointer(
            child: ValueListenableBuilder(
              valueListenable: _sign,
              builder: (context, sign, _) => AnimatedSwitcher(
                duration: focusDuration,
                child: sign == null ? null : Align(key: ValueKey(_signPlace), alignment: _signPlace, child: sign),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Says for a moment what a finger has done.
class HandSign extends StatelessWidget {
  const HandSign({super.key, required this.icon, this.text, this.level});

  final IconData icon;
  final String? text;

  /// From 0 to 1, for what goes up and down.
  final double? level;

  @override
  Widget build(BuildContext context) => _Ground(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Icon(icon, size: 30, color: Palette.text),
        if (text case final String text)
          Text(text, style: TextStyles.label.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
        if (level case final double level) SizedBox(width: 90, child: ProgressLine(progress: level)),
      ],
    ),
  );
}

class _Ground extends StatelessWidget {
  const _Ground({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.all(8),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    decoration: BoxDecoration(color: Palette.scrim, borderRadius: BorderRadius.circular(Sizes.radius)),
    child: child,
  );
}

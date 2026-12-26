import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../input/hands.dart';
import 'motion.dart';

/// Two fingers are always meant for this, also where one of them would have been for something else around it. One alone is
/// only where the page [takesOne].
class _Pinch extends ScaleGestureRecognizer {
  _Pinch() : super(supportedDevices: fingers);

  bool takesOne = false;
  int _count = 0;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    if (++_count > 1) {
      resolve(GestureDisposition.accepted);
    }
  }

  @override
  void resolve(GestureDisposition disposition) {
    if (disposition == GestureDisposition.rejected || takesOne || _count > 1) {
      super.resolve(disposition);
    }
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _count = 0;
    super.didStopTrackingLastPointer(pointer);
  }
}

enum _Move {
  none,

  /// To the page before or after.
  turn,

  /// Along a page that is longer than the screen, and then to the next.
  slide,

  /// Over a page that is shown larger.
  look,
  pinch,
}

/// What fingers do on something that fills the screen and has others before and after it: a photo, a page of a comic, a page
/// of a book. All in one place, because each of them has to know of the others.
///
/// - A pull takes the page along, with the one that follows at its side. At either end it gives way only a little.
/// - Two fingers make it larger, and one then moves it about. Where it ends, the next pull turns it.
/// - Two taps come close to a place, and go back.
///
/// It also shows how pages turn that a key, a tap or a slideshow turned, as `PageTurner` does without fingers. Every page
/// needs a key of its own.
class PageHand extends StatefulWidget {
  const PageHand({
    super.key,
    required this.id,
    required this.pageAt,
    required this.onTurn,
    required this.direction,
    required this.textDirection,
    this.axis = Axis.horizontal,
    this.isAnimated = true,
    this.zoom,
    this.onZoom,
    this.onSlide,
    this.onTap,
  });

  /// Of the page shown. With another one it was turned.
  final Object id;

  /// The page shown with 0, the one after it with 1 and the one before it with -1. Null where there is none.
  final Widget? Function(int step) pageAt;

  /// Goes on with 1 and back with -1, also past either end. Completes once the page is another one, or stays the same.
  final Future<void> Function(int direction) onTurn;

  /// How it was turned last by something else than a finger. See `PageTurner.direction`.
  final int direction;

  /// Which side the next page comes from.
  final TextDirection textDirection;
  final Axis axis;

  /// Whether a turn by something else is to be seen, rather than just its end.
  final bool isAnimated;

  /// How large the page is shown. Null while it cannot be made larger.
  final PictureZoom? zoom;

  /// It [isHeld] while fingers are on it. Else it glides there.
  final void Function(PictureZoom zoom, {required bool isHeld})? onZoom;

  /// Goes [by] some heights of the screen along a page that is longer than that. Returns how much is left past its end. Null
  /// where all of it is in sight. See [onZoom] for [isHeld].
  final double Function(double by, {required bool isHeld})? onSlide;

  /// For a finger alone. Null leaves taps to whatever is around this, and then there are no two taps either.
  final ValueChanged<Offset>? onTap;

  @override
  State<PageHand> createState() => _PageHandState();
}

class _PageHandState extends State<PageHand> with SingleTickerProviderStateMixin {
  /// From where on a page turns that is let go, in pages. A quick finger turns it anyway.
  static const _far = 0.25;
  static const _quick = 400.0;

  /// How much of a pull there is to see where no page follows, and how far that has to go to mean it.
  static const _give = 0.3;
  static const _farAtEnd = 0.15;

  /// What is let go while it moves glides on for as long as it would take at this speed.
  static const _glide = 0.18;

  /// Hardly larger is as good as not.
  static const _least = 1.08;

  /// How far the pages are from their places, in pages. Below 0 the next one comes in.
  late final _place = AnimationController.unbounded(vsync: this, value: 0)..addStatusListener(_onRest);
  _Move _move = _Move.none;

  /// Of the finger, also past an end where the pages follow less.
  double _pulled = 0;

  /// The way someone let a page go, until it is another one.
  int _turning = 0;

  /// What was shown before, while it is on its way out, and which side that is.
  ({Widget page, int step})? _left;

  /// As they were built last. Moving them builds nothing.
  final _pages = <int, Widget?>{};

  Offset _down = Offset.zero;
  double _scaled = 1;

  /// What fingers have made of it. They move more often than the page is built.
  PictureZoom? _held;

  /// Since these fingers came down.
  bool _hasPinched = false;
  int _fingers = 0;
  Offset _tapped = Offset.zero;

  bool get _isAcross => widget.axis == Axis.horizontal;

  /// 1 where the next page comes from the right or from below.
  int get _way => _isAcross && widget.textDirection == TextDirection.rtl ? -1 : 1;

  double get _extent => _isAcross ? context.size!.width : context.size!.height;

  bool get _isClose => widget.zoom?.isClose ?? false;

  Duration get _time => wantsLessMotion(context) ? Duration.zero : scrollDuration;

  @override
  void didUpdateWidget(PageHand old) {
    super.didUpdateWidget(old);
    if (old.id == widget.id) {
      return;
    }

    final byHand = _turning;
    _turning = 0;
    if (byHand != 0) {
      _leave(-byHand);
      _place.value += byHand;
      _settle();
    } else if (widget.isAnimated && _move == _Move.none) {
      _leave(-widget.direction);
      _place.value = widget.direction.toDouble();
      _settle();
    } else {
      _left = null;
      _pulled = _place.value = 0;
    }
  }

  @override
  void dispose() {
    _place.dispose();
    super.dispose();
  }

  void _leave(int step) {
    final shown = _pages[0];
    _left = shown == null ? null : (page: shown, step: step);
  }

  void _onRest(AnimationStatus status) {
    if (status == AnimationStatus.completed && _left != null && _turning == 0) {
      setState(() => _left = null);
    }
  }

  void _settle([double to = 0]) {
    _pulled = 0;
    unawaited(_place.animateTo(to, duration: _time, curve: Curves.easeOutCubic));
  }

  // One finger, to the page before or after.

  void _startTurn() {
    _place.stop();
    // More may be there by now than when this was built.
    _pages.removeWhere((step, _) => step != 0);
    _left = null;
    _turning = 0;
    _pulled = _place.value;
    _move = _Move.turn;
  }

  void _turnBy(double moved) {
    _pulled += moved / _extent * _way;
    final hasOne = _pageAt(_pulled < 0 ? 1 : -1) != null;
    _place.value = hasOne ? _pulled.clamp(-1.0, 1.0) : _pulled * _give;
  }

  void _endTurn(double speed) {
    final direction = _pulled < 0 ? 1 : -1;
    final hasOne = _pageAt(direction) != null;
    final isQuick = speed.abs() > _quick;
    final isMeant =
        _pulled != 0 && (isQuick ? speed * _way * direction < 0 : _pulled.abs() > (hasOne ? _far : _farAtEnd));
    if (!isMeant) {
      return _settle();
    }

    if (!hasOne) {
      _settle();
      return unawaited(widget.onTurn(direction));
    }

    _turning = direction;
    _settle(-direction.toDouble());
    unawaited(_turn(direction));
  }

  Future<void> _turn(int direction) async {
    await widget.onTurn(direction);
    // The page is built anew by then if it is another one.
    await WidgetsBinding.instance.endOfFrame;
    if (mounted && _turning == direction) {
      _turning = 0;
      _settle();
    }
  }

  // One finger, for what a page holds.

  void _slideBy(double moved) {
    if (_place.value == 0) {
      final rest = widget.onSlide!(-moved / _extent, isHeld: true);
      if (rest != 0) {
        _turnBy(-rest * _extent);
      }
      return;
    }

    // First back to where the page is in its place.
    final before = _pulled;
    _turnBy(moved);
    if (before * _pulled <= 0) {
      final past = _pulled;
      _pulled = _place.value = 0;
      widget.onSlide!(-past, isHeld: true);
    }
  }

  void _endSlide(double speed) {
    if (_place.value != 0) {
      return _endTurn(speed);
    }

    widget.onSlide!(-speed * _glide / _extent, isHeld: false);
  }

  void _startOne(Offset moved) {
    if (_isClose) {
      final turns =
          _isAcross && moved.dx.abs() > moved.dy.abs() && !widget.zoom!.canPull(isRight: moved.dx > 0) && !_hasPinched;
      turns ? _startTurn() : _move = _Move.look;
      _held = widget.zoom;
    }
  }

  void _onDrag(DragUpdateDetails update) =>
      _move == _Move.slide ? _slideBy(update.primaryDelta!) : _turnBy(update.primaryDelta!);

  void _onDragStart(DragStartDetails _) {
    _startTurn();
    if (widget.onSlide != null) {
      _move = _Move.slide;
    }
  }

  void _onDragEnd(double speed) {
    final move = _move;
    _move = _Move.none;
    switch (move) {
      case _Move.slide:
        _endSlide(speed);
      case _Move.turn:
        _endTurn(speed);
      case _:
        break;
    }
  }

  // Two fingers, and one on something that is close.

  void _onScaleStart(ScaleStartDetails start) {
    if (start.pointerCount < 2) {
      return _startOne(start.localFocalPoint - _down);
    }

    _hasPinched = true;
    _scaled = 1;
    if (widget.zoom != null) {
      _move = _Move.pinch;
      _held = widget.zoom;
      _settle();
    }
  }

  void _onScale(ScaleUpdateDetails update) {
    final moved = update.focalPointDelta;
    switch (_move) {
      case _Move.turn:
        _turnBy(moved.dx);
      case _Move.look:
        _show(_held!.pull(right: moved.dx, down: moved.dy));
      case _Move.pinch when update.pointerCount > 1:
        final middle = update.localFocalPoint - context.size!.center(Offset.zero);
        final closer = _held!.by(update.scale / _scaled, right: middle.dx, down: middle.dy);
        _scaled = update.scale;
        _show(closer.pull(right: moved.dx, down: moved.dy));
      case _:
        break;
    }
  }

  void _show(PictureZoom zoom) => widget.onZoom!(_held = zoom, isHeld: true);

  void _onScaleEnd(ScaleEndDetails end) {
    final speed = end.velocity.pixelsPerSecond;
    final move = _move;
    _move = _Move.none;
    switch (move) {
      case _Move.turn:
        _endTurn(speed.dx);
      case _Move.look:
        widget.onZoom!(_held!.pull(right: speed.dx * _glide, down: speed.dy * _glide), isHeld: false);
      case _Move.pinch:
        final zoom = _held!;
        widget.onZoom!(zoom.scale < _least ? zoom.reset() : zoom, isHeld: false);
      case _:
        break;
    }
  }

  void _onDoubleTap() {
    if (widget.zoom case final PictureZoom zoom) {
      final middle = _tapped - context.size!.center(Offset.zero);
      widget.onZoom!(zoom.toggle(right: middle.dx, down: middle.dy), isHeld: false);
    }
  }

  void _onPointerDown(PointerDownEvent event) {
    if (!fingers.contains(event.kind)) {
      return;
    }

    if (_fingers++ == 0) {
      _down = event.localPosition;
      _hasPinched = false;
    }
  }

  void _onPointerUp(PointerEvent event) => _fingers -= fingers.contains(event.kind) ? 1 : 0;

  void _onCancel() {
    if (_move == _Move.turn || _move == _Move.slide) {
      _settle();
    }
    _move = _Move.none;
  }

  Map<Type, GestureRecognizerFactory> _gestures(BuildContext context) {
    final settings = MediaQuery.maybeGestureSettingsOf(context);
    void listen(DragGestureRecognizer drag) => drag
      ..onStart = _onDragStart
      ..onUpdate = _onDrag
      ..onEnd = ((end) => _onDragEnd(end.primaryVelocity!))
      ..onCancel = _onCancel
      ..onlyAcceptDragOnThreshold = true
      ..gestureSettings = settings;
    return {
      _Pinch: GestureRecognizerFactoryWithHandlers<_Pinch>(
        _Pinch.new,
        (pinch) => pinch
          ..takesOne = _isClose
          ..onStart = _onScaleStart
          ..onUpdate = _onScale
          ..onEnd = _onScaleEnd
          ..gestureSettings = settings,
      ),
      // What is close goes anywhere, and so one finger is then for the one above.
      if (!_isClose && _isAcross)
        HorizontalDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<HorizontalDragGestureRecognizer>(
          () => HorizontalDragGestureRecognizer(supportedDevices: fingers),
          listen,
        ),
      if (!_isClose && !_isAcross)
        VerticalDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<VerticalDragGestureRecognizer>(
          () => VerticalDragGestureRecognizer(supportedDevices: fingers),
          listen,
        ),
      if (widget.onTap case final ValueChanged<Offset> onTap) ...{
        TapGestureRecognizer: GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
          () => TapGestureRecognizer(supportedDevices: fingers),
          (tap) => tap
            ..onTapUp = ((tap) => onTap(tap.localPosition))
            ..gestureSettings = settings,
        ),
        if (widget.zoom != null)
          DoubleTapGestureRecognizer: GestureRecognizerFactoryWithHandlers<DoubleTapGestureRecognizer>(
            () => DoubleTapGestureRecognizer(supportedDevices: fingers),
            (taps) => taps
              ..onDoubleTapDown = ((tap) => _tapped = tap.localPosition)
              ..onDoubleTap = _onDoubleTap
              ..gestureSettings = settings,
          ),
      },
    };
  }

  @override
  Widget build(BuildContext context) {
    _pages
      ..clear()
      ..[0] = widget.pageAt(0);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      onScrollLeft: _isAcross ? () => unawaited(widget.onTurn(_way)) : null,
      onScrollRight: _isAcross ? () => unawaited(widget.onTurn(-_way)) : null,
      onScrollUp: _isAcross ? null : () => unawaited(widget.onTurn(1)),
      onScrollDown: _isAcross ? null : () => unawaited(widget.onTurn(-1)),
      child: Listener(
        onPointerDown: _onPointerDown,
        onPointerUp: _onPointerUp,
        onPointerCancel: _onPointerUp,
        child: RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          gestures: _gestures(context),
          child: ClipRect(
            child: AnimatedBuilder(
              animation: _place,
              builder: (context, _) => Stack(fit: StackFit.expand, children: [..._buildPages()]),
            ),
          ),
        ),
      ),
    );
  }

  Iterable<Widget> _buildPages() sync* {
    for (final step in const [-1, 0, 1]) {
      final place = step + _place.value;
      final page = place.abs() >= 1 ? null : _pageAt(step);
      if (page != null) {
        yield FractionalTranslation(
          key: page.key,
          translation: _isAcross ? Offset(place * _way, 0) : Offset(0, place),
          child: RepaintBoundary(child: page),
        );
      }
    }
  }

  Widget? _pageAt(int step) => switch (_left) {
    (:final page, step: final leftStep) when leftStep == step => page,
    _ => _pages.putIfAbsent(step, () => widget.pageAt(step)),
  };
}

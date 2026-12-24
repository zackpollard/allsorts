import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../input/back.dart';
import '../input/hands.dart';
import '../platform/platform.dart';
import '../scope.dart';
import 'page_change.dart';
import 'way_back.dart';

enum _Puller { finger, system }

/// Wants only a finger that goes the way back. One that goes the other way may be scrolling something.
class _Sideways extends HorizontalDragGestureRecognizer {
  _Sideways() : super(supportedDevices: fingers);

  /// 1 is to the right, and -1 to the left.
  int way = 1;

  @override
  bool hasSufficientGlobalDistanceToAccept(PointerDeviceKind pointerDeviceKind, double? deviceTouchSlop) =>
      globalDistanceMoved * way > 0 && super.hasSufficientGlobalDistanceToAccept(pointerDeviceKind, deviceTouchSlop);
}

/// As [_Sideways].
class _Down extends VerticalDragGestureRecognizer {
  _Down() : super(supportedDevices: fingers);

  @override
  bool hasSufficientGlobalDistanceToAccept(PointerDeviceKind pointerDeviceKind, double? deviceTouchSlop) =>
      globalDistanceMoved > 0 && super.hasSufficientGlobalDistanceToAccept(pointerDeviceKind, deviceTouchSlop);
}

/// Goes back with a finger that pulls from the edge of the screen, or by what the system tells where it watches that edge
/// itself, as Android does.
///
/// A page that can be pulled follows, see [PulledRoute]. Everything else stays where it is, with a sign of what happens once
/// the finger is lifted: a page that fills the screen, one that wants to be asked first, and a menu.
class PullBack extends StatefulWidget {
  const PullBack({super.key, required this.navigator, required this.child});

  final GlobalKey<NavigatorState> navigator;
  final Widget child;

  @override
  State<PullBack> createState() => _PullBackState();
}

class _PullBackState extends State<PullBack> with WidgetsBindingObserver {
  static const _edge = 24.0;

  /// From where on it goes back: for a page the part of its way, for the sign the length.
  static const _farPage = 1 / 3;
  static const _farSign = 72.0;
  static const _signSize = 48.0;

  /// In units for each second. Of a finger that is quicker, only the direction counts.
  static const _quick = 400.0;

  final _sideways = _Sideways();
  final _down = _Down();

  /// The finger on the glass that may pull. One that comes later does not.
  int? _finger;
  bool _isCalledOff = false;

  _Puller? _puller;

  /// What follows. Null while there is only the sign.
  PulledRoute<dynamic>? _route;
  double _length = 0;

  /// How high the finger is, and how far. Null while there is no sign.
  final _sign = ValueNotifier<({double height, double length})?>(null);

  @override
  void initState() {
    super.initState();
    for (final (axis, pull) in <(Axis, DragGestureRecognizer)>[(Axis.horizontal, _sideways), (Axis.vertical, _down)]) {
      pull
        ..onStart = ((start) => _onStart(axis, start))
        ..onUpdate = _onUpdate
        ..onEnd = _onEnd
        // Where nothing else wants the finger, it still has to move first.
        ..onlyAcceptDragOnThreshold = true;
    }
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sideways.gestureSettings = _down.gestureSettings = MediaQuery.gestureSettingsOf(context);
    _sideways.way = Directionality.of(context) == TextDirection.rtl ? -1 : 1;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sideways.dispose();
    _down.dispose();
    _sign.dispose();
    super.dispose();
  }

  /// What can be left. The first page is not.
  ModalRoute<dynamic>? get _front {
    ModalRoute<dynamic>? front;
    widget.navigator.currentState?.popUntil((route) {
      front = route is ModalRoute<dynamic> && !route.isFirst ? route : null;
      return true;
    });
    return front;
  }

  PulledRoute<dynamic>? get _pullable => switch (_front) {
    final PulledRoute<dynamic> route when route.canBePulled => route,
    _ => null,
  };

  void _onEdge(PointerDownEvent event) {
    if (_puller == null && _finger == null && _front != null) {
      _finger = event.pointer;
      _sideways.addPointer(event);
    }
  }

  /// Hears of a finger after everything on the page, so that a list or a line that wants the movement has it.
  void _onDown(PointerDownEvent event) {
    final isAtEdge = event.pointer == _finger;
    if (_puller != null || _finger != null && !isAtEdge) {
      return;
    }

    switch (_pullable?.axis) {
      case Axis.vertical:
        _finger = event.pointer;
        _down.addPointer(event);
      // Android has its own way back, and people there know a pull from the middle of a page as something else.
      case Axis.horizontal when !isAtEdge && ServicesScope.of(context).platform.backAtStart == BackAtStart.nothing:
        _finger = event.pointer;
        _sideways.addPointer(event);
      case _:
    }
  }

  void _onUp(PointerEvent event) {
    if (event.pointer == _finger) {
      _finger = null;
      _isCalledOff = event is PointerCancelEvent;
    }
  }

  void _onStart(Axis axis, DragStartDetails start) {
    if (_puller != null) {
      return;
    }

    final route = _pullable;
    _begin(_Puller.finger, route?.axis == axis ? route : null);
    if (_route == null) {
      _sign.value = (height: start.localPosition.dy, length: 0);
    }
  }

  void _onUpdate(DragUpdateDetails update) {
    if (_puller != _Puller.finger) {
      return;
    }

    _length += update.primaryDelta! * _direction;
    _route == null ? _sign.value = (height: update.localPosition.dy, length: max(0, _length)) : _route!.pull(_share);
  }

  void _onEnd(DragEndDetails end) {
    if (_puller != _Puller.finger) {
      return;
    }

    final speed = end.primaryVelocity! * _direction;
    final isFar = _route == null ? _length >= _farSign : _share >= _farPage;
    _end(goesBack: !_isCalledOff && (speed.abs() > _quick ? speed > 0 : isFar));
  }

  /// Which way leads back.
  int get _direction => _route?.axis == Axis.vertical ? 1 : _sideways.way;

  double get _share {
    final size = context.size!;
    return (_length / (_route!.axis == Axis.vertical ? size.height : size.width)).clamp(0, 1);
  }

  void _begin(_Puller puller, PulledRoute<dynamic>? route) => setState(() {
    _puller = puller;
    _route = route;
    _length = 0;
  });

  void _end({required bool goesBack}) {
    final route = _route;
    _sign.value = null;
    setState(() => _puller = _route = null);
    if (route != null) {
      route.letGo(goesBack: goesBack);
    } else if (goesBack && _front != null) {
      goBack();
    }
  }

  /// What does not follow is left to the app as the key is, once it is over. So is a button of the system.
  @override
  bool handleStartBackGesture(PredictiveBackEvent event) {
    if (_puller == _Puller.system) {
      _end(goesBack: false);
    }

    final route = _pullable;
    if (_puller != null || route == null || event.isButtonEvent) {
      return false;
    }

    _begin(_Puller.system, route);
    route.pull(event.progress);
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent event) =>
      _puller == _Puller.system ? _route!.pull(event.progress) : null;

  @override
  void handleCommitBackGesture() => _puller == _Puller.system ? _end(goesBack: true) : null;

  @override
  void handleCancelBackGesture() => _puller == _Puller.system ? _end(goesBack: false) : null;

  @override
  Widget build(BuildContext context) {
    if (!ServicesScope.of(context).platform.isNear) {
      return widget.child;
    }

    final direction = Directionality.of(context);
    double startOf(EdgeInsets insets) => direction == TextDirection.rtl ? insets.right : insets.left;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onDown,
      onPointerUp: _onUp,
      onPointerCancel: _onUp,
      child: Stack(
        fit: StackFit.expand,
        children: [
          AbsorbPointer(absorbing: _puller != null, child: widget.child),
          if (startOf(MediaQuery.systemGestureInsetsOf(context)) == 0)
            PositionedDirectional(
              start: 0,
              top: 0,
              bottom: 0,
              width: startOf(MediaQuery.viewPaddingOf(context)) + _edge,
              // In front, so that it hears of a finger before a row that ends there.
              child: Listener(behavior: HitTestBehavior.translucent, onPointerDown: _onEdge),
            ),
          ValueListenableBuilder(
            valueListenable: _sign,
            builder: (context, sign, _) => sign == null
                ? const SizedBox.shrink()
                : PositionedDirectional(
                    start: startOf(MediaQuery.viewPaddingOf(context)) + 8,
                    top: sign.height - _signSize / 2,
                    child: Opacity(
                      opacity: min(1, sign.length / _farSign),
                      child: BackSign(size: _signSize, isOn: sign.length >= _farSign),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

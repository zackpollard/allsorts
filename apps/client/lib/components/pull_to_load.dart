import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../icons.dart';
import '../input/hands.dart';
import '../input/scrolling.dart';
import '../scope.dart';
import '../screens/attempt.dart';
import '../theme.dart';
import 'edges.dart';

/// A finger that pulls the list in here down from its top loads it again. What was there stays until then. Only on
/// whole pages: a panel closes when someone pulls it down. When one of these is in another, the list belongs to the
/// closest one around it.
class PullToLoad extends StatelessWidget {
  const PullToLoad({super.key, required this.onLoad, this.goToStart, required this.child});

  /// What it throws is said in passing.
  final Future<void> Function() onLoad;

  /// Leads back to where it begins, for what is no list. Returns false when it is there already.
  final bool Function()? goToStart;
  final Widget child;

  /// Loads what is on the page [around] again, as if someone had pulled its list down. What is no list and was moved goes
  /// to its start instead.
  static void loadIn(BuildContext around) {
    final found = _findIn(around);
    if (!(found?.widget.goToStart?.call() ?? false)) {
      found?.load();
    }
  }

  /// The first one, and of several around each other the closest one to the list.
  static _PullState? _findIn(BuildContext around) {
    _PullState? found;
    around.visitChildElements(
      (child) => found ??=
          _findIn(child) ?? (child is StatefulElement && child.state is _PullState ? child.state as _PullState : null),
    );
    return found;
  }

  @override
  Widget build(BuildContext context) {
    final hands = Hands.of(context);
    final isOnPage = hands != null && (ModalRoute.of(context)?.opaque ?? true);
    return isOnPage ? _Pull(hands: hands, onLoad: onLoad, goToStart: goToStart, child: child) : child;
  }
}

class _Pull extends StatefulWidget {
  const _Pull({required this.hands, required this.onLoad, required this.goToStart, required this.child});

  final Hands hands;
  final Future<void> Function() onLoad;
  final bool Function()? goToStart;
  final Widget child;

  @override
  State<_Pull> createState() => _PullState();
}

class _PullState extends State<_Pull> with TickerProviderStateMixin {
  static const _size = 44.0;

  /// Between the top of the list and the sign.
  static const _gap = 12.0;

  /// How far a finger has to pull.
  static const _enough = 128.0;

  /// How much of that it has pulled.
  late final _pulled = AnimationController(vsync: this, duration: scrollDuration);
  late final _turning = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  /// Down is more. Less than nothing while the list has gone the other way.
  double _way = 0;
  bool _isPulling = false;
  bool _isLoading = false;

  /// Where the sign comes to.
  double _top = 0;

  @override
  void dispose() {
    _pulled.dispose();
    _turning.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification notification) {
    switch (notification) {
      case ScrollStartNotification(dragDetails: _?):
        _isPulling = _canStart(notification);
        _way = 0;
      case OverscrollNotification(:final DragUpdateDetails dragDetails) ||
              ScrollUpdateNotification(:final DragUpdateDetails dragDetails)
          when _isPulling:
        _way += dragDetails.primaryDelta ?? 0;
        _pulled.value = _way / _enough;
      case ScrollUpdateNotification() || ScrollEndNotification() when _isPulling:
        _isPulling = false;
        unawaited(_letGo());
      case _:
        break;
    }
    return false;
  }

  bool _canStart(ScrollNotification notification) {
    final ScrollNotification(:metrics, :depth, context: list!) = notification;
    if (_isLoading || depth > 0 || metrics.axis != Axis.vertical || metrics.extentBefore > 0) {
      return false;
    }

    if (!widget.hands.hasFinger || list.findAncestorStateOfType<_PullState>() != this) {
      return false;
    }

    final top = (list.findRenderObject()! as RenderBox).localToGlobal(
      Offset.zero,
      ancestor: context.findRenderObject(),
    );
    setState(() => _top = max(top.dy, WithinEdges.of(context).top) + _gap);
    return true;
  }

  void load() {
    if (_isLoading) {
      return;
    }

    setState(() => _top = max(_top, WithinEdges.of(context).top + _gap));
    _pulled.value = 1;
    unawaited(_letGo());
  }

  Future<void> _letGo() async {
    if (_pulled.value == 1) {
      setState(() => _isLoading = true);
      unawaited(_turning.repeat());
      await attempt(context, widget.onLoad);
      if (!mounted) {
        return;
      }

      _turning.stop();
      setState(() => _isLoading = false);
    }
    unawaited(_pulled.reverse());
  }

  /// The sign takes the place of what a list shows otherwise when there is no more of it.
  bool _onOverscroll(OverscrollIndicatorNotification notification) {
    if (_isPulling && notification.leading) {
      notification.disallowIndicator();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => ScrollConfiguration(
    behavior: ListBehavior(hands: widget.hands, isPulled: ServicesScope.of(context).platform.atHand.value.touch),
    child: NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: NotificationListener<OverscrollIndicatorNotification>(
        onNotification: _onOverscroll,
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            widget.child,
            Positioned(
              top: _top,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: AnimatedBuilder(animation: _pulled, builder: (_, _) => _sign()),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _sign() => Visibility(
    visible: _pulled.value > 0,
    child: FadeTransition(
      opacity: _pulled,
      child: SlideTransition(
        position: _pulled.drive(Tween(begin: const Offset(0, -1), end: Offset.zero)),
        child: RepaintBoundary(
          child: DecoratedBox(
            decoration: const BoxDecoration(color: Palette.surfaceRaised, shape: BoxShape.circle),
            child: SizedBox.square(
              dimension: _size,
              child: RotationTransition(
                turns: _isLoading ? _turning : _pulled.drive(Tween(begin: 0.5, end: 1)),
                child: Icon(
                  AppIcons.refresh,
                  size: 24,
                  color: _pulled.value < 1 && !_isLoading ? Palette.textMuted : Palette.text,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

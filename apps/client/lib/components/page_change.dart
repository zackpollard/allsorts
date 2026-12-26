import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../scope.dart';
import '../theme.dart';
import 'motion.dart';

/// Where a page comes from under a finger, and goes back to.
enum PageWay {
  /// From the end of the page before, as the next one after it.
  side,

  /// From below, as what plays does. It can be pulled down as well.
  below,

  /// From nowhere, but it can be pulled down, as a photo can.
  over,

  /// From nowhere. A page that fills the screen stays where it is, because a video cannot be moved about with it.
  none,
}

/// A page of the app. Under a finger it moves, and can be pulled back to where it came from. Everywhere else pages fade into
/// each other: sliding whole screens is too much for older TVs.
class PageChange<T> extends PageRoute<T> with PulledRoute<T> {
  PageChange({required this.way, required this.page});

  /// How far a page gives way to the one that comes over it.
  static const _givesWay = 0.25;
  static const _shade = 0.5;

  final PageWay way;
  final Widget page;

  /// Whether a finger has moved it on its way. Only that takes it anywhere with [PageWay.over].
  bool _isPulled = false;

  @override
  Axis get axis => way == PageWay.below || way == PageWay.over ? Axis.vertical : Axis.horizontal;

  @override
  bool get moves => way != PageWay.none && PulledRoute.canMoveIn(navigator!.context);

  @override
  Duration get transitionDuration => moves ? pageDuration : routeDuration;

  @override
  bool get maintainState => true;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  /// A page stays in its place behind a menu or a question.
  @override
  bool canTransitionTo(TransitionRoute<dynamic> next) => next is PageChange && next.way == PageWay.side;

  @override
  void pull(double share) {
    _isPulled = true;
    super.pull(share);
  }

  @override
  bool didPop(T? result) {
    _isPulled = _isPulled && !controller!.isCompleted;
    return super.didPop(result);
  }

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) => page;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (!moves || way == PageWay.over && !_isPulled) {
      return FadeTransition(opacity: animation, child: child);
    }

    final missing = 1 - animation.value;
    final aside = missing - _givesWay * secondaryAnimation.value;
    final offset = switch (axis) {
      Axis.vertical => Offset(0, missing),
      Axis.horizontal when Directionality.of(context) == TextDirection.rtl => Offset(-aside, 0),
      Axis.horizontal => Offset(aside, 0),
    };
    return IgnorePointer(
      // What is below counts again as soon as this one is on its way out.
      ignoring: animation.status == AnimationStatus.reverse,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: Palette.black.withValues(alpha: _shade * animation.value)),
          FractionalTranslation(
            translation: offset,
            child: ColoredBox(color: Palette.background, child: child),
          ),
        ],
      ),
    );
  }
}

/// What a finger can pull back to where it came from, see `PullBack`. It is drawn straight by its [animation]. A curve on
/// top of that would take it away from under the finger, so the way there and back has one already.
mixin PulledRoute<T> on ModalRoute<T> {
  static const _curve = Curves.easeOutCubic;

  /// Whether pages move for whoever is there now. Android and iPhones each have a setting of their own against it.
  static bool canMoveIn(BuildContext context) {
    final platform = ServicesScope.of(context).platform;
    return platform.isNear &&
        platform.atHand.value.touch &&
        !wantsLessMotion(context) &&
        !MediaQuery.disableAnimationsOf(context);
  }

  /// Whether it moves. Else it fades, and nothing can be pulled.
  bool get moves;

  /// Which way it moves.
  Axis get axis;

  bool get canBePulled => moves && popGestureEnabled;

  @override
  TickerFuture didPush() {
    final arrival = super.didPush();
    return moves ? controller!.animateTo(1, curve: _curve) : arrival;
  }

  @override
  bool didPop(T? result) {
    // Something else may be at hand than when it came.
    controller!.reverseDuration = reverseTransitionDuration;
    final isGone = super.didPop(result);
    if (moves && !controller!.isDismissed) {
      controller!.animateBack(0, curve: _curve);
    }
    return isGone;
  }

  /// To where only [share] of its way is left. Another page may have come over it since, and then it waits.
  void pull(double share) {
    if (isCurrent) {
      controller!.value = 1 - share;
    }
  }

  /// Goes back, or comes all the way again, as one does that began to keep Back for itself meanwhile. It never stays half
  /// open.
  void letGo({required bool goesBack}) {
    if (goesBack && isCurrent && popDisposition == RoutePopDisposition.pop) {
      navigator!.pop();
    } else if (isActive) {
      controller!.animateTo(1, curve: _curve);
    }
  }
}

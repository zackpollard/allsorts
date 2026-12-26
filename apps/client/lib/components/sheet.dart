import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../i18n.dart';
import '../icons.dart';
import '../theme.dart';
import 'edges.dart';
import 'motion.dart';
import 'way_back.dart';

/// How much at the top of a page the sheets over it leave in sight, such as the picture of a video that goes on. It is
/// the same for those that open from them.
class InSight extends InheritedNotifier<ValueListenable<double>> {
  const InSight({super.key, required ValueListenable<double> height, required super.child}) : super(notifier: height);

  static double _heightOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<InSight>()?.notifier!.value ?? 0;
}

/// A menu or a question, with the page it is about still in sight behind it. What is in it comes and goes by itself. On a
/// narrow page that is a [SheetPage], and one that opens from another takes its place, with a way back to it.
class OverRoute<T> extends PageRoute<T> {
  OverRoute(this.builder, {required BuildContext from})
    : _inSight = from.getInheritedWidgetOfExactType<InSight>()?.notifier;

  final WidgetBuilder builder;
  final ValueListenable<double>? _inSight;

  /// What is in front of it, which may be on its way out.
  Route<Object?>? _next;

  /// Whether another one is in front of it, or behind it.
  bool get _isCovered => _next is OverRoute;
  bool _isOverOther = false;

  @override
  bool get opaque => false;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => routeDuration;

  @override
  void didChangeNext(Route<Object?>? next) {
    _next = next;
    super.didChangeNext(next);
  }

  @override
  void didChangePrevious(Route<Object?>? previous) {
    _isOverOther = previous is OverRoute;
    super.didChangePrevious(previous);
  }

  /// Goes away, with the menus that were opened from it. A page that was opened since stays, with all that lies over it.
  void leave() {
    if (!isActive) {
      return;
    }

    if (_next case final OverRoute<Object?> next) {
      next.leave();
    }
    isCurrent ? navigator!.pop() : navigator!.removeRoute(this);
  }

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) =>
      switch (_inSight) {
        final ValueListenable<double> height => InSight(
          height: height,
          child: Builder(builder: builder),
        ),
        null => builder(context),
      };
}

/// How an [OverRoute] looks on a narrow page, where a panel at the side would hide all of it: it comes up from below. It
/// is as high as what is in it, and scrolls from nine tenths of the page on. A finger pulls it down again.
class SheetPage extends StatelessWidget {
  const SheetPage({super.key, this.title, this.action, this.foot, required this.child});

  /// What it is. Without one it says so itself.
  final String? title;

  /// A button at the end of the line with the title.
  final Widget? action;

  /// What stays in sight below everything that scrolls: the one thing to do here.
  final Widget? foot;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context)! as OverRoute<Object?>;
    return Stack(
      fit: StackFit.expand,
      children: [
        // The one behind it has made it dark already.
        if (!route._isOverOther)
          Padding(
            padding: EdgeInsets.only(top: InSight._heightOf(context)),
            child: FadeTransition(
              opacity: route.animation!,
              child: const ColoredBox(color: Palette.scrim),
            ),
          ),
        FadeTransition(
          opacity: route._isCovered ? ReverseAnimation(route.secondaryAnimation!) : kAlwaysCompleteAnimation,
          child: Beside(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: _Sheet(title: title, isOverOther: route._isOverOther, action: action, foot: foot, child: child),
            ),
          ),
        ),
      ],
    );
  }
}

/// Stands in the middle of what is left for it. In a sheet it takes only what it needs, because that is as high as what
/// is in it.
class InMiddle extends StatelessWidget {
  const InMiddle({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => _InSheet.of(context)
      ? Padding(
          padding: EdgeInsets.only(top: 24, bottom: 24 + WithinEdges.lowerOf(context)),
          child: Center(heightFactor: 1, child: child),
        )
      : Center(child: child);
}

class _InSheet extends InheritedWidget {
  const _InSheet({required super.child});

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_InSheet>() != null;

  @override
  bool updateShouldNotify(_InSheet old) => false;
}

class _Sheet extends StatefulWidget {
  const _Sheet({
    required this.title,
    required this.isOverOther,
    required this.action,
    required this.foot,
    required this.child,
  });

  final String? title;
  final bool isOverOther;
  final Widget? action;
  final Widget? foot;
  final Widget child;

  @override
  State<_Sheet> createState() => _SheetState();
}

class _SheetState extends State<_Sheet> with SingleTickerProviderStateMixin {
  /// Of the page. What is behind it stays to be seen.
  static const _most = 0.9;
  static const _corners = Radius.circular(20);

  /// Of the title. More would leave no room for what is below it.
  static const _titleLines = 4;

  /// Around what is in it. Rows of a menu are lit up a little further than their words go.
  static const _inset = 8.0;

  /// Below its last line, more than what the system has there.
  static const _clear = 8.0;

  /// In which it goes out above the buttons of the system. That is less than what a row has below its words.
  static const _fade = 20.0;

  /// Points a second from which a finger throws the sheet, instead of putting it somewhere.
  static const _throw = 500.0;

  /// How much of it has to be out of the way for it to go when it is let go at rest.
  static const _enough = 0.3;

  late final _pull = _Pull(vsync: this);
  final _box = GlobalKey();

  /// A finger can also be on what does not scroll, or change from one to the other, so the sheet counts them itself.
  final _fingers = <int>{};
  VelocityTracker? _speed;

  @override
  void dispose() {
    _pull.dispose();
    super.dispose();
  }

  void _onDown(PointerDownEvent event) {
    _fingers.add(event.pointer);
    _speed = VelocityTracker.withKind(event.kind)..addPosition(event.timeStamp, event.position);
    _pull.hold();
  }

  void _onMove(PointerMoveEvent event) => _speed?.addPosition(event.timeStamp, event.position);

  Future<void> _onLeave(PointerEvent event) async {
    _fingers.remove(event.pointer);
    if (_fingers.isNotEmpty) {
      return;
    }

    _pull.isHeld = false;
    if (_pull.value == 0) {
      return;
    }

    final speed = event is PointerUpEvent ? _speed!.getVelocity().pixelsPerSecond.dy : 0.0;
    final isGoing = speed.abs() > _throw ? speed > 0 : _pull.value > _box.currentContext!.size!.height * _enough;
    if (isGoing) {
      await Navigator.of(context).maybePop();
    }
    // It may have a reason to stay.
    if (mounted && ModalRoute.of(context)!.isCurrent) {
      _pull.release(isAtOnce: wantsLessMotion(context));
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final edges = WithinEdges.of(context);
    final keyboard = media.viewInsets.bottom;
    // Nothing of the system is there while the keyboard is.
    final lower = keyboard > 0 ? 0.0 : edges.bottom;
    // While someone types there is no room to spare.
    final above = keyboard > 0 ? 0.0 : InSight._heightOf(context);
    final highest = [
      media.size.height * _most,
      media.size.height - keyboard - edges.top - _clear,
      media.size.height - above,
    ].reduce(min).clamp(0.0, double.infinity);
    final foot = widget.foot;
    final sheet = Listener(
      onPointerDown: _onDown,
      onPointerMove: _onMove,
      onPointerUp: _onLeave,
      onPointerCancel: _onLeave,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onVerticalDragUpdate: (drag) => _pull.take(drag.delta.dy),
        child: _InSheet(
          child: Container(
            key: _box,
            constraints: BoxConstraints(maxHeight: highest),
            padding: EdgeInsetsDirectional.only(start: _inset + edges.start, end: _inset + edges.end),
            decoration: const BoxDecoration(
              color: Palette.surface,
              borderRadius: BorderRadius.vertical(top: _corners),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _Grip(),
                if (widget.title != null || widget.isOverOther) _head(),
                Flexible(
                  child: MediaQuery(
                    data: media.copyWith(
                      padding: EdgeInsets.zero,
                      viewPadding: EdgeInsets.only(bottom: foot == null ? lower + _clear : 0),
                      viewInsets: EdgeInsets.zero,
                    ),
                    child: Stack(
                      fit: StackFit.passthrough,
                      children: [
                        ScrollConfiguration(
                          behavior: _SheetScrolling(ScrollConfiguration.of(context), _pull),
                          child: widget.child,
                        ),
                        if (foot == null && lower > 0 && WithinEdges.hasButtonsOf(context))
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            height: lower + _fade,
                            child: const EdgeFade.below(length: _fade, ground: Palette.surface),
                          ),
                      ],
                    ),
                  ),
                ),
                if (foot != null) Padding(padding: EdgeInsets.fromLTRB(8, 12, 8, 12 + lower), child: foot),
              ],
            ),
          ),
        ),
      ),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: _enter(
        ListenableBuilder(
          listenable: _pull,
          builder: (context, child) => Transform.translate(offset: Offset(0, _pull.value), child: child),
          child: wantsLessMotion(context)
              ? sheet
              // More of it may come once the server has answered.
              : AnimatedSize(
                  duration: routeDuration,
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: sheet,
                ),
        ),
      ),
    );
  }

  Widget _enter(Widget sheet) {
    final entrance = ModalRoute.of(context)!.animation!;
    return wantsLessMotion(context)
        ? FadeTransition(opacity: entrance, child: sheet)
        : SlideTransition(
            position: Tween(
              begin: const Offset(0, 1),
              end: Offset.zero,
            ).animate(CurvedAnimation(parent: entrance, curve: Curves.easeOutCubic)),
            child: sheet,
          );
  }

  Widget _head() => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      children: [
        if (widget.isOverOther) const _Arrow() else const SizedBox(width: 16),
        Expanded(
          child: Text(
            widget.title ?? '',
            style: TextStyles.title,
            maxLines: _titleLines,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        widget.action ?? const SizedBox(width: 16),
      ],
    ),
  );
}

/// Says that the sheet can be pulled.
class _Grip extends StatelessWidget {
  const _Grip();

  @override
  Widget build(BuildContext context) => Center(
    heightFactor: 1,
    child: Container(
      width: 36,
      height: 4,
      margin: const EdgeInsets.only(top: 10, bottom: 14),
      decoration: BoxDecoration(color: Palette.textMuted, borderRadius: BorderRadius.circular(2)),
    ),
  );
}

/// Back to the sheet before this one.
class _Arrow extends StatelessWidget {
  const _Arrow();

  static const _size = 48.0;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: t('back'),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => Navigator.of(context).maybePop(),
      child: const SizedBox.square(
        dimension: _size,
        child: Icon(AppIcons.back, size: 22, color: Palette.text),
      ),
    ),
  );
}

/// How far a finger has pulled the sheet down. What is in it scrolls first and last: the sheet only goes once the list is
/// at its top, and is back in its place before the list goes on.
class _Pull extends ChangeNotifier {
  _Pull({required TickerProvider vsync}) {
    _return = AnimationController(vsync: vsync, duration: routeDuration)
      ..addListener(() => _set(_from * (1 - Curves.easeOutCubic.transform(_return.value))));
  }

  late final AnimationController _return;
  double _from = 0;

  double get value => _value;
  double _value = 0;

  /// Whether a finger is on it. Two of them on a touchpad only scroll.
  bool isHeld = false;

  void _set(double value) {
    if (value != _value) {
      _value = value;
      notifyListeners();
    }
  }

  /// Uses of a finger's way [by] what is for the sheet, when the list still has [above] to go to its top. Returns what is
  /// left for the list.
  double take(double by, {double above = 0}) {
    if (!isHeld) {
      return by;
    }

    if (by < 0) {
      final back = max(by, -_value);
      _set(_value + back);
      return by - back;
    }

    final forList = _value > 0 ? 0.0 : min(by, max(0.0, above));
    _set(_value + by - forList);
    return forList;
  }

  /// Someone has it in their hand, wherever it was going.
  void hold() {
    isHeld = true;
    _return.stop();
  }

  /// Back to its place.
  void release({required bool isAtOnce}) {
    _from = _value;
    isAtOnce ? _set(0) : _return.forward(from: 0);
  }

  @override
  void dispose() {
    _return.dispose();
    super.dispose();
  }
}

/// Lists in a sheet share the finger with it.
class _SheetScrolling extends ScrollBehavior {
  const _SheetScrolling(this._around, this._pull);

  final ScrollBehavior _around;
  final _Pull _pull;

  @override
  Set<PointerDeviceKind> get dragDevices => _around.dragDevices;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      _SheetPhysics(_pull, parent: _around.getScrollPhysics(context));

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) =>
      _around.buildScrollbar(context, child, details);

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) =>
      axisDirectionToAxis(details.direction) == Axis.vertical
      ? child
      : _around.buildOverscrollIndicator(context, child, details);

  @override
  bool shouldNotify(_SheetScrolling old) => old._pull != _pull || old._around != _around;
}

class _SheetPhysics extends ScrollPhysics {
  const _SheetPhysics(this._pull, {super.parent});

  final _Pull _pull;

  @override
  _SheetPhysics applyTo(ScrollPhysics? ancestor) => _SheetPhysics(_pull, parent: buildParent(ancestor));

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) => position.axisDirection == AxisDirection.down
      ? super.applyPhysicsToUserOffset(position, _pull.take(offset, above: position.pixels - position.minScrollExtent))
      : super.applyPhysicsToUserOffset(position, offset);

  /// The list stays where it is while the sheet goes one way or the other.
  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) =>
      _pull.value > 0 ? null : super.createBallisticSimulation(position, velocity);
}

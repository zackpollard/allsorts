import 'dart:async';
import 'dart:math';

import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/back.dart';
import '../input/hands.dart';
import '../scope.dart';
import '../theme.dart';
import 'edges.dart';
import 'finger_hold.dart';
import 'observe.dart';
import 'room.dart';
import 'under_top.dart';

/// Lies around a menu or a question. A click or a tap there closes it, as Back does. To a screen reader it is a button
/// that comes after what is in there, because not every device has a key for that.
class Beside extends StatelessWidget {
  const Beside({super.key, required this.child});

  /// Takes the clicks on itself.
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      ServicesScope.maybeOf(context)?.platform.isNear ?? false ? _Beside(child: child) : child;
}

class _Beside extends StatefulWidget {
  const _Beside({required this.child});

  final Widget child;

  @override
  State<_Beside> createState() => _BesideState();
}

class _BesideState extends State<_Beside> {
  /// The second half of the double click that opened this does not close it.
  final _opening = Timer(doublePressDelay, () {});

  @override
  void dispose() {
    _opening.cancel();
    super.dispose();
  }

  void _close() => _opening.isActive ? null : goBack();

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      Semantics(
        container: true,
        sortKey: const OrdinalSortKey(1),
        button: true,
        label: t('close'),
        onTap: _close,
        onDismiss: _close,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: _close,
          onSecondaryTap: _close,
        ),
      ),
      Semantics(container: true, explicitChildNodes: true, sortKey: const OrdinalSortKey(0), child: widget.child),
    ],
  );
}

/// Keeps Back for something on the page that the keys have to leave first. Someone with the mouse or with fingers
/// never went there, so for them Back leaves the page.
class BackForKeys extends StatelessWidget {
  const BackForKeys({super.key, required this.isKept, this.isBegun = false, required this.onBack, required this.child});

  final bool isKept;

  /// Whether something was begun on the page that Back ends first for everyone.
  final bool isBegun;
  final VoidCallback onBack;
  final Widget child;

  @override
  Widget build(BuildContext context) => switch (Hands.of(context)) {
    final Hands hands => Observe(
      hands.inUse,
      builder: (context, hand) => _keep(isKept: isBegun || isKept && hand == Hand.keys),
    ),
    null => _keep(isKept: isBegun || isKept),
  };

  Widget _keep({required bool isKept}) =>
      PopScope(canPop: !isKept, onPopInvokedWithResult: (didPop, _) => didPop ? null : onBack(), child: child);
}

/// A page with the way back at its top, which stays there while the page scrolls. It is in the margin where that has room
/// for it. Else it has a line above the title, or a column beside a page that is low, see [Room.hasColumn]. Across the room
/// there is none, because the remote has a key for it.
class WithWayBack extends StatefulWidget {
  const WithWayBack({super.key, this.isPassing = false, this.isDown = false, required this.child});

  /// Whether it is there only as long as the pointer is, for what fills the screen.
  final bool isPassing;

  /// Whether a finger pulls the page down to leave it. The arrow points there then.
  final bool isDown;
  final Widget child;

  @override
  State<WithWayBack> createState() => _WithWayBackState();
}

class _WithWayBackState extends State<WithWayBack> {
  static const _lineHeight = Room.lineTop + Sizes.corner;

  /// Below the line, where a page begins to go out.
  static const _fade = 28.0;

  /// Whether the page has scrolled under it.
  bool _isOver = false;
  final _scrolled = ValueNotifier(0.0);

  @override
  void dispose() {
    _scrolled.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Services(:platform, :hands) = ServicesScope.of(context);
    if (!platform.isNear || !ModalRoute.canPopOf(context)!) {
      return widget.child;
    }

    final room = Room.of(context);
    final edges = WithinEdges.of(context);
    return Observe(
      platform.atHand,
      builder: (context, _) {
        final arrow = BackArrow(isBare: widget.isDown && Hands.canTouch(context), isDown: widget.isDown);
        final (:start, :top) = BackArrow.placeIn(context, hasColumn: _hasColumn(room));
        return Stack(
          fit: StackFit.expand,
          children: [
            widget.isPassing ? widget.child : _buildPage(room),
            if (room.hasLine && !widget.isPassing)
              FadeUnderTop(isShown: _isOver, height: _lineHeight + _fade, length: _fade),
            PositionedDirectional(
              top: top + edges.top,
              start: start + edges.start,
              child: switch (hands) {
                final Hands hands when widget.isPassing => Observe(
                  hands.inUse,
                  builder: (context, hand) => hand == Hand.keys ? const SizedBox.shrink() : arrow,
                ),
                _ => arrow,
              },
            ),
          ],
        );
      },
    );
  }

  bool _hasColumn(Room room) => room.hasColumn && !widget.isPassing;

  Widget _buildPage(Room room) => MoreEdges(
    more: EdgeInsetsDirectional.only(start: _hasColumn(room) ? Room.column : 0),
    child: UnderTop(
      top: Room.lineTop,
      height: Sizes.corner,
      onChange: (isUnder) => setState(() => _isOver = isUnder),
      onScroll: (length) => _scrolled.value = length,
      child: PageScroll(length: room.hasLine ? _scrolled : null, child: widget.child),
    ),
  );
}

/// The way back over something that fills the screen and shows it by itself. A mouse always has it, and a finger only while
/// it [isNeeded], because it would lie on the picture. Belongs into a [Stack].
class PassingArrow extends StatelessWidget {
  const PassingArrow({super.key, required this.isNeeded});

  final bool isNeeded;

  @override
  Widget build(BuildContext context) {
    final hands = Hands.near(context);
    if (hands == null) {
      return const SizedBox.shrink();
    }

    final (:start, :top) = BackArrow.placeIn(context);
    final edges = WithinEdges.of(context);
    return PositionedDirectional(
      start: start + edges.start,
      top: top + edges.top,
      child: Observe(
        hands.inUse,
        builder: (context, hand) =>
            hand == Hand.mouse || hand == Hand.finger && isNeeded ? const BackArrow() : const SizedBox.shrink(),
      ),
    );
  }
}

/// The arrow, lit while it [isOn].
class BackSign extends StatelessWidget {
  const BackSign({super.key, required this.size, required this.isOn, this.isBare = false, this.isDown = false});

  static const iconSize = 22.0;

  /// Of one that [isBare], as large as the other signs in its line.
  static const bareIconSize = 26.0;

  /// That one is flat.
  static const downIconSize = 32.0;

  final double size;
  final bool isOn;

  /// See [BackArrow.isBare].
  final bool isBare;

  /// See [WithWayBack.isDown].
  final bool isDown;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: isOn ? Palette.focus : (isBare ? Palette.clear : Palette.scrim),
      shape: BoxShape.circle,
    ),
    child: Icon(
      isDown ? AppIcons.down : AppIcons.back,
      size: switch (this) {
        BackSign(isDown: true) => downIconSize,
        BackSign(isBare: true) => bareIconSize,
        _ => iconSize,
      },
      color: isOn ? Palette.onFocus : Palette.text,
    ),
  );
}

/// Goes back once for each click. A finger that stays on it goes all the way home.
class BackArrow extends StatefulWidget {
  const BackArrow({super.key, this.isBare = false, this.isDown = false});

  /// Without a ground of its own, where everything around it stands on one shade.
  final bool isBare;

  /// See [WithWayBack.isDown]. Only for a finger.
  final bool isDown;

  static double sizeIn(BuildContext context) => Hands.canTouch(context) ? 48 : 40;

  /// Beside what the system has there. A low page [hasColumn] unless it fills the screen.
  static ({double start, double top}) placeIn(BuildContext context, {bool hasColumn = false}) {
    final size = sizeIn(context);
    final room = Room.of(context);
    return switch (room) {
      _ when hasColumn => (start: (Room.column - size) / 2, top: 10),
      Room(isAmple: true) => (start: (room.margin - size) / 2, top: _middle - size / 2),
      // What it draws is in line with the words below it, as far as the edge of the screen has room for the rest.
      _ => (start: max(8, room.margin - (size - BackSign.iconSize) / 2), top: Room.lineTop),
    };
  }

  /// In line with what is in the corner of the screen.
  static const _middle = 47.0;

  @override
  State<BackArrow> createState() => _BackArrowState();
}

class _BackArrowState extends State<BackArrow> {
  bool _isPointed = false;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: t('back'),
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isPointed = true),
      onExit: (_) => setState(() => _isPointed = false),
      child: FingerHold(
        onHold: () => goHome(context),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: goBack,
          child: BackSign(
            size: BackArrow.sizeIn(context),
            isOn: _isPointed,
            isBare: widget.isBare,
            isDown: widget.isDown && Hands.canTouch(context),
          ),
        ),
      ),
    ),
  );
}

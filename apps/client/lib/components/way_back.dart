import 'dart:async';

import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/back.dart';
import '../input/mouse.dart';
import '../scope.dart';
import '../theme.dart';
import 'edges.dart';
import 'observe.dart';
import 'room.dart';

/// Lies around a menu or a question. A click there closes it, as Back does.
class Beside extends StatelessWidget {
  const Beside({super.key, required this.child});

  /// Takes the clicks on itself.
  final Widget child;

  @override
  Widget build(BuildContext context) => Mouse.of(context) == null ? child : _Beside(child: child);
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
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: _close,
        onSecondaryTap: _close,
      ),
      widget.child,
    ],
  );
}

/// Keeps Back for something on the page that the keys have to leave first. Someone with the mouse in their hand never
/// went there, so for them Back leaves the page.
class BackForKeys extends StatelessWidget {
  const BackForKeys({super.key, required this.isKept, this.isBegun = false, required this.onBack, required this.child});

  final bool isKept;

  /// Whether something was begun on the page that Back ends first for everyone.
  final bool isBegun;
  final VoidCallback onBack;
  final Widget child;

  @override
  Widget build(BuildContext context) => switch (Mouse.of(context)) {
    final Mouse mouse => Observe(
      mouse.isShown,
      builder: (context, isShown) => _keep(isKept: isBegun || isKept && !isShown),
    ),
    null => _keep(isKept: isBegun || isKept),
  };

  Widget _keep({required bool isKept}) =>
      PopScope(canPop: !isKept, onPopInvokedWithResult: (didPop, _) => didPop ? null : onBack(), child: child);
}

/// A page with the way back at its top, for whoever has only a mouse in their hand. It is in the margin, so the page
/// needs no room for it, or above the title where the margin is too small. Only at a desk: across the room, the remote
/// has a key for it.
class WithWayBack extends StatelessWidget {
  const WithWayBack({super.key, this.isPassing = false, required this.child});

  /// Whether it is there only as long as the pointer is, for what fills the screen.
  final bool isPassing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final services = ServicesScope.of(context);
    if (!services.platform.isAtDesk || !ModalRoute.canPopOf(context)!) {
      return child;
    }

    const arrow = BackArrow();
    final edges = WithinEdges.of(context);
    final (:start, :top) = BackArrow.placeIn(Room.of(context));
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        PositionedDirectional(
          top: top + edges.top,
          start: start + edges.start,
          child: switch (services.mouse) {
            final Mouse mouse when isPassing => Observe(
              mouse.isShown,
              builder: (context, isShown) => isShown ? arrow : const SizedBox.shrink(),
            ),
            _ => arrow,
          },
        ),
      ],
    );
  }
}

/// Goes back once for each click.
class BackArrow extends StatefulWidget {
  const BackArrow({super.key});

  static const size = 40.0;

  /// Around the arrow, inside of its circle.
  static const _inset = (size - _iconSize) / 2;
  static const _iconSize = 22.0;

  static ({double start, double top}) placeIn(Room room) => room.hasWideMargins
      ? (start: (room.margin - size) / 2, top: 27)
      : (start: room.margin - _inset, top: Room.lineTop);

  @override
  State<BackArrow> createState() => _BackArrowState();
}

class _BackArrowState extends State<BackArrow> {
  bool _isPointed = false;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: t('back'),
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isPointed = true),
      onExit: (_) => setState(() => _isPointed = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: goBack,
        child: Container(
          width: BackArrow.size,
          height: BackArrow.size,
          decoration: BoxDecoration(color: _isPointed ? Palette.focus : Palette.scrim, shape: BoxShape.circle),
          child: Icon(AppIcons.back, size: BackArrow._iconSize, color: _isPointed ? Palette.onFocus : Palette.text),
        ),
      ),
    ),
  );
}
